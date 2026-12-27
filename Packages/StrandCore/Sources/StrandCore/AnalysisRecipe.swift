import Foundation
import WhoopStore

/// The fork's analysis recipe lineage (AI-n): which version the stored derived values mean, and what a
/// migration from an older recipe has to redo. Moved out of `IntelligenceEngine` (Android plan B3 step 2) so
/// every platform reads one recipe; the rules for bumping it are in `docs/fork/AGENT_RULES.md`.
public enum AnalysisRecipe {
    /// Version of the *meaning* of persisted derived scores. App marketing/build versions are
    /// deliberately unrelated: bump this only when an analytics change makes existing scores stale.
    // v2: RyanBR v11 changes persisted analysis inputs/outputs (including absolute nightly skin
    // temperature and scoring-source handling). Existing v1 rows need one bounded refresh.
    //
    // v3: the 2026-09-09 upstream sync (through 5cb134711) moves scored VALUES, not just how they are
    // presented, so a row computed under v2 no longer means what the current code would produce for the
    // same inputs. Each of these changes an output on some subset of nights:
    //   • #1990/#1982 an UNUSABLE resting-HR baseline is treated as absent, so Charge stops scoring
    //     against foldHistory's synthetic ~75 bpm midpoint on a cold-start install;
    //   • #1978 an absent HRV baseline now refuses to score at all, where the raw overload could
    //     previously return a Charge carrying no HRV term;
    //   • #1977 an out-of-domain strain denominator is rejected rather than producing a number;
    //   • RMSSD is WITHHELD on a night whose R-R over-counts, so those nights lose a wrong avgHrv
    //     (and with it the baseline contribution that wrong value was making);
    //   • #1943 a resting-HR bin must be well-populated AND physiologically plausible to win the
    //     night's floor, which moves restingHr on nights with a thin or dropout-driven bin;
    //   • the final HR/HRV window now CLOSES on the session end, so a sample sitting exactly on an
    //     aligned boundary counts — it moves sessionRestingHR and avgHRV on those nights;
    //   • heart-rate recovery now requires ONE CONTINUOUS effort rather than a sum of bursts;
    //   • #1984 nights fragmented under minSleepMin are bridged, which changes the staged night, its
    //     totals and therefore Rest;
    //   • #2015 a day's motion is re-folded only when that day's gravity moved.
    // The migration is the existing bounded 21-day forced pass (`runAnalysisMaintenance`): it is the
    // narrowest interval this can prove, since every one of the above is a per-night derivation and the
    // engine's own scoring window is 21 nights. Nights older than that keep their v2 values until they
    // are re-scored for another reason — the same contract v1→v2 shipped with.
    //
    // NOT part of this bump: the skin-temp absolute backfill for nights OUTSIDE that window. It is its
    // own resumable walker (`SkinTempBackfillWalker`), fill-only on a NULL column, and reachable
    // deliberately rather than on launch.
    // v4 repairs recipe v3's destructive legacy-RR interaction. v3 correctly gated over-counted tagged
    // streams, but older databases had no transport provenance, so it replaced recent HRV/Recovery with
    // nil even though the prior value was the only recoverable result. v4 restores those legacy values as
    // explicitly unverified, while new tagged data is reconciled before scoring and remains gated if it is
    // still physically impossible. The bounded 21-day pass restores the same affected window; raw samples
    // and manual sleep corrections are untouched.
    // v5 changes workout-source precedence from winner-takes-all rows to canonical fused sessions and
    // makes Cardio Load additive in raw TRIMP. The standard resumable 21-day pass refreshes recent
    // workout-derived daily outputs; fusion links and raw source rows are additive and never erased.
    // v6 admits the source-neutral native strength log into the canonical workout spine. Existing v5
    // installs must revisit the bounded workout window so a session first logged in NOOP contributes
    // exactly once after its Apple Health mirror is fused. Native sets and source rows are never erased.
    // v7 (2026-09 upstream sync) changes which R-R beat is scored and at what value. A WHOOP 5 now prefers
    // its native history over the standard 0x2A37 copy of the same beat, and restores the standard copy
    // stored before #2195 from its spec conversion (2.34 % low) to the milliseconds the strap sent. The
    // same pass carries #2042 (Charge re-scored with the night's skin-temperature deviation) and #2220
    // (a pass no longer deletes and re-creates detected workouts). Legacy unlabelled rows keep scoring,
    // so no night loses HRV or Charge to the update. Bounded 21-day pass; no raw row is rewritten.
    // v8 separates legacy custom Lab Book percentage rows from their count-valued siblings. The
    // transactionally versioned marker migration moves identifiable percent-unit rows and rebuilds both
    // daily projections before its own cursor advances; the bounded analysis pass then refreshes recent
    // consumers that may have read the old projected key. User-entered readings and raw samples remain.
    // AI-9 moves the Training Load cardio lane from Edwards' %HRmax zones to Banister's TRIMP over
    // heart-rate reserve (resting rate = median of the week around each session; b = 1.92 / 1.67 /
    // 1.795 by profile). The stored per-session loads change meaning, so the migration fills the cardio
    // load ledger with the new method — the whole history where heart rate remains, newest first,
    // resumable. No daily row changes: Effort keeps its own recipe, so an install already at AI-8 runs
    // no daily pass at all. Rows of the old method are kept, unread.
    // AI-10 (2026-09-26 upstream sync) changes what several nights and days are scored from: the daily
    // resting HR comes from the primary sleep session rather than the night with the lowest bin (#2358); a
    // 5-min HRV window counts only with `HRVAnalyzer.minBeats` clean intervals; a refused main night's HRV is
    // no longer replaced by the day's naps (#2426); a WHOOP 4 beat labelled as type-47 history outranks the
    // standard-BLE copy of it; an Oura ring is scored from one beat channel per window (#2423) with records
    // a redrain stored twice collapsed (#2456); and today's live Effort uses the manual HRmax override
    // (#2460). All are per-night or per-day derivations inside the engine's window, so the migration is
    // the standard bounded 21-day pass; no raw row is rewritten and the cardio ledger is not refilled.
    // AI-11 (2026-09-28) takes the daily resting HR back to the lowest 5-min bin, now of the primary
    // session: AI-10 had carried #2358's whole-session mean, which reads ~9–10 bpm higher and moved Effort,
    // Fitness Age, energy, workout detection and the Health export with it (docs/fork/decisions.md;
    // ryanbr/noop#2522). The primary-session selection (the nap fix) stays, and the mean stays recorded as
    // the `rhr_primary_session` shadow metric. The pass reaches back to `restingHRMeanWindowStart` so no day
    // scored with the mean survives; no raw row is rewritten and the cardio ledger is not refilled.
    // AI-12 (2026-09-28) changes which R-R beats every HRV, respiration and Charge input is built from: a
    // WHOOP's delivery paths (history, standard 0x2A37, realtime) are chosen per five-minute segment instead
    // of per beat, so a drifting offset between the strap's and the phone's clocks can no longer splice the
    // two copies of a beat into one train (`RRTransportReconciler`, #1118). Per-night derivations inside
    // the engine's window, so the standard bounded 21-day pass; no raw row is rewritten and the cardio
    // ledger is not refilled.
    // AI-13 (2026-09-29) corrects stored session energy NOOP computed with Keytel. Keytel was fitted on
    // 47–120 kg regular exercisers and priced a 212 kg wearer's walks at three times their cost; energy
    // model v8 prices sessions by pace or by heart rate against the day's aerobic ceiling. The migration
    // re-prices every manual row whose stored figure reproduces an old formula on the strap's heart rate
    // (`Repository.correctLegacyWorkoutEnergy`), records it as computed, and has Apple Health rewrite the
    // corrected span. Marked entered figures are left alone. No daily row is re-scored.
    // AI-14 (2026-09-29) retries AI-13 across every physical and canonical workout owner and
    // recognizes live GPS summaries when the later offloaded HR trace differs from live capture.
    // AI-15 (2026-09-30) runs it again with the day's real resting rate: AI-13/AI-14 read it from
    // imported rows only, which end at the last WHOOP export, so rows were recognised and priced
    // without one. Rows already marked computed are priced again as they stand.
    // AI-16 (2026-09-30) fills average, peak and Effort into Apple Health workouts that came without them,
    // from the band's trace where it covers the session, else the workout's own Watch minutes
    // (`Repository.fillAppleWorkoutHeartRate`, stored beside the rows in `workoutHeartRateFill`). Effort
    // uses the day's own resting rate or a Watch reading within three days. Cardio-load rows priced
    // without a trace are freed for those sessions. No daily row is re-scored.
    // AI-17 (2026-10-01) re-scores the standard window after the upstream sync through 7f396e98e. Three
    // inputs to stored daily rows moved: SleepStagerV2's deep prior drops from 0.18 to 0.15 on PSG evidence
    // (upstream bbeb20e83), a WHOOP 5/MG's 500 ms filler beats at rest are marked suspect and leave every
    // R-R read (WhoopStore v74, upstream 2d0b01d8a), and an unmatched WRIST_OFF tail ends where sustained
    // heart rate resumes instead of at the window end (upstream 7f1e42f7b). The daily resting HR also no
    // longer falls back to a nap's nadir when the main night has none (upstream 5de051909). Per-night
    // derivations inside the engine's window, so the standard bounded 21-day pass; no raw row is rewritten
    // beyond the v74 mark and the cardio ledger is not refilled.
    // AI-18 (2026-10-04) re-scores the standard window after the upstream sync through 9f98f811a (12.0.0).
    // The Charge baselines (HRV, resting HR, respiration, skin temperature) now fold only nights inside
    // the 21-day window, and an imported WHOOP history only seeds them until the wearer's own nights are
    // trusted, then drops out (`ChargeBaselines`, upstream #2525). Before, a finished import kept about a
    // third of the weight for good, so a stored Charge still leaned on months-old vendor nights. Per-night
    // derivations inside the engine's window, so the standard bounded 21-day pass (raw strap history is
    // kept about 35 days, so older days have nothing to re-score from); no raw row is rewritten and the
    // cardio ledger is not refilled.
    // AI-19 (2026-10-06) repairs retained Apple daily projections in resumable batches (see its block in
    // `runAnalysisMaintenance`). No daily row is re-scored.
    // AI-20 (2026-10-09) re-scores the standard window after the upstream sync through 18de275ef (12.1.0
    // test beta). Charge now leaves out an optional personal baseline that is not yet usable: the
    // respiration and Effort baselines, like resting HR before them, no longer enter the score or its
    // drivers until they are trusted (upstream 0b7294054). Before, a thin respiration or Effort baseline
    // still moved a stored Charge. Per-night derivations inside the engine's window, so the standard
    // bounded 21-day pass; no raw row is rewritten and the cardio ledger is not refilled.
    // AI-21 (2026-10-12, fork AgeLess) changes what the stored AgeLess weeks mean: VO₂max no longer comes from
    // the non-exercise weekly estimate but from an entered value, Apple Health or walks and runs; lean mass
    // enters from body fat; and a week without the four band measures has no age. The migration deletes
    // every AgeLess weekly row, so the next pass rebuilds all weeks from banked inputs. Banked zone minutes
    // are kept (their raw HR is gone). No daily row is re-scored and the cardio ledger is not refilled.
    // AI-22 (2026-10-12, fork AgeLess) rebuilds the AgeLess weeks once more: the training-based VO₂max now
    // comes from the one estimator Training Load reads (fused sessions, the cardio load's trace, the week's
    // median resting HR as the reference) instead of AgeLess's own copy, and a first run banks zone minutes
    // over every day the raw heart rate still covers. The migration deletes the AgeLess weeks and the
    // training VO₂max days AI-21 banked; zone minutes are kept. No daily row is re-scored.
    // AI-23 (2026-10-13, fork AgeLess) stores what each week's measures stand on: days with data, banked zone
    // days, strength sessions, VO₂max readings and the days of the newest VO₂max and body-fat readings, for the
    // detail screen's basis lines. No stored value changes meaning, but every week written before has none of
    // them, so the migration deletes the AgeLess weeks once more and the next pass rebuilds them all. Zone
    // minutes are kept. No daily row is re-scored.
    // AI-24 (2026-10-13, fork AgeLess) changes which VO₂max a week reads: an entered value now stands only until
    // two newer measurements arrive (a year at most), and Apple Health leads only while it measured in the last
    // 30 days, else walks and runs do. Weeks stored under the old order can name a VO₂max the new one would not,
    // so the AgeLess weeks are deleted once more and the next pass rebuilds them; zone minutes are kept. No daily
    // row is re-scored. VO₂max goals set before this re-read their start once (`rebaselineVO2maxGoals`).
    // AI-25 (2026-10-13, fork GPS elevation) changes the training-based VO₂max that AgeLess weeks read: a walk
    // or run whose climb is known (NOOP's barometer, Apple Health's ascent, an imported file) now pays the
    // ACSM uphill term for the metres climbed per minute, where before every session counted as level. Weeks
    // stored under the flat assumption can carry a lower VO₂max, so the AgeLess weeks are deleted once more
    // and the next pass rebuilds them; zone minutes are kept. No daily row is re-scored, no workout row is
    // touched and the cardio ledger is not refilled. Goal starts are not re-read. Climbs that Apple Health
    // delivers later (the one-time elevation read) clear the weeks again when that read completes.
    // AI-26 (2026-10-14, fork AgeLess) takes the estimate from walks and runs out of AgeLess. A lab check against
    // 981 treadmill tests showed it does not track measured VO₂max at walking pace, and a pulse raised by
    // medication or a meal reads as effort. A week's VO₂max is now an entered value (a year) or Apple Health's
    // readings (six months), else none; long walks give only a pulse-free lower bound shown beside it. Stored
    // weeks can name a VO₂max the new rule would not, so the AgeLess weeks are deleted once more and the next pass
    // rebuilds them; zone minutes are kept. No daily row is re-scored. VO₂max goals re-read their start once more.
    // AI-27 (2026-10-15, fork AgeLess) stops crediting body fat below the lean-mass target. The body-fat study's
    // curve is J-shaped with its lowest risk near 25 % body fat, so less fat than the target shows no further
    // benefit; before, up to 3 points earned years. Stored weeks can carry that credit, so the AgeLess weeks are
    // deleted once more and the next pass rebuilds them; zone minutes are kept. No daily row is re-scored and no
    // goal start is re-read (a body-fat goal is kept in kilograms and not priced).
    // AI-28 (2026-10-20, fork) reads the daily stress proxy against the nights after a manual "Recalibrate
    // baseline" only (HRV on its epoch, resting HR on the recovery epoch). Stored rows are gap-filled and never
    // overwritten, so the days whose 30-row window reaches back across the cut kept a reading against the reset
    // baseline. The migration recomputes NOOP's own rows on those days (`repairStressProxyAfterRecalibration`)
    // and leaves imported WHOOP rows alone; nothing happens without a recalibration. No daily row is re-scored.
    // AI-29 (2026-10-21, fork AgeLess) changes where a week's daily steps come from: the app's one step resolver
    // (`Repository.resolvedSteps`: the strap's count, then Apple Health, then the motion estimate) instead of the
    // strap's computed daily row alone. A WHOOP 4.0 sends no step count, so its rows carry none and AgeLess never
    // gave such a wearer an age, however many nights; a 5.0 or MG day without a strap count now takes the phone's.
    // The current week without an age also stores why (`HealthspanWindow.Gap`). Stored weeks can average other
    // steps, so the AgeLess weeks are deleted once more and the next pass rebuilds them; zone minutes are kept. No
    // daily row is re-scored and no goal start is re-read.
    // AI-30 (2026-10-21, fork) reads Apple Health's body fat and lean mass in the one body resolver
    // (`Repository.bodyMetrics`). Both arrive as daily metric points under `apple-health`, which the resolver
    // never read: AgeLess, the Katch–McArdle basal rate, the Body page, body goals and the coach saw only body
    // fat typed into NOOP. AgeLess weeks can now carry a lean mass they lacked, so they are deleted once more and
    // rebuilt (zone minutes kept). A wearer on Katch–McArdle has energy days priced without a body fat that
    // existed, so the energy window (`Repository.energyRefreshMaxDays`) is priced again; every other formula
    // reads no body fat and is left alone. No daily row is re-scored.
    // AI-31 (2026-10-25, fork, Android plan C1) is the first recipe under the one rule (D19): a bump rebuilds every
    // derived value from the stored inputs instead of re-scoring a window chosen per recipe. Every day with raw
    // strap data is scored again, the weekly scores, the stress proxy, the daily rhythm rows, workout heart-rate
    // fills, the cardio load ledger, the energy history and the AgeLess weeks are rebuilt (`RebuildStep`). Raw
    // samples are never rewritten, and no value an import or the wearer supplied is replaced. What the daily
    // pass already did for recent days now reaches the whole history: a workout without heart rate gets it from
    // the strap trace, and a corrected night keeps its bed and wake times while its stages are derived again.
    // AI-31 changes no formula: what moves is every day scored under an older recipe or outside the windows
    // the earlier migrations re-scored, which now reads what the current code produces.
    // AI-32 (2026-10-28, fork, #2438 step 0) resolves the maximum heart rate in one place (`MaxHeartRate`): the
    // manual setting, else the level held for five samples in workouts on two days of the 90 before a day,
    // else Gellish (192 − 0.007 × age²) instead of Tanaka, all in whole bpm. Effort, workout detection and
    // scores, zones, workout energy, AgeLess, the VO₂max fallback and the coach read it. The workout peaks
    // are banked over the whole raw history first (`RebuildStep.workoutPeaks`), then the full rebuild runs.
    // AI-32 also carries #2438 step 1, the new Effort curve: each reading weighs e^(0.5646 (x − 55) / 10) per
    // minute (x in % HRR, faded out below 20 %), the load maps to a × ln(1 + load / k) on 0–21 with a soft cap
    // (a 5.4591, k 12.2245, fitted on WHOOP's Strain of the contributed workouts). Below 50 % HRR only workout
    // time counts. Edwards' zones and the Banister option for Effort are gone (the Training Load lane keeps its
    // own Banister TRIMP); every day, workout and detected bout is scored again by the rebuild.
    // Its own number although AI-31 has not shipped in a release: the testing build of 2026-10-26 carries
    // AI-31, so a store that ran it would otherwise keep its history on the old maximum (decisions.md).
    // AI-32 also applies the selected V3 conservative sleep-onset pipeline to raw-backed history;
    // imported and wearer-corrected bounds remain authoritative. V2 retains its original detector.
    // AI-32 also carries three sleep changes adopted from other forks (2026-10-30), riding on it because it has
    // not shipped: the nightly respiratory rate averages each window's breath intervals around their median
    // instead of taking the grid-quantised median; off-wrist time inside a kept sleep run is cut out of it; and
    // the V2 staging (V2 and V3) holds deep back for 20 min after sleep onset. The full rebuild re-derives them.
    // AI-33 (2026-11-01, fork) carries two analysis fixes adopted from open ryanbr PRs: a short run no longer
    // merges into a neighbour across a data gap longer than maxGapMin (#2849), so a worn night after a
    // charger gap is kept; and a five-minute SDNN segment that fails the beat-spread or beat-value gate
    // supplies no daily SDNN (#2722). Its own number because the testing build of 2026-10-30 (`f8b2c1273`)
    // already carries AI-32 (decisions, 2026-10-28: a testing build counts as shipped).
    // AI-33 also carries the AgeLess sleep consistency of a night split by a wake (reinmaker/noop #76): the
    // night is the day's bridged main-night group, scored at its last wake rather than at the end of its
    // longest fragment. The healthspanReset step re-derives every AgeLess week from it.
    // AI-33 is also the first rebuild after the WHOOP-import skin-temperature repair (Iskrata/noop): imported rows
    // carried the export's absolute °C in skinTempDevC. That is a repair of stored inputs with its own cursor
    // (WhoopImporter.repairAbsoluteSkinTempIfNeeded, run at launch before prepareAnalysisRecipe), not a step.
    // AI-33 also keeps a sleep run under minSleepMin that directly continues an accepted run within
    // nightContinuationGapMin (gdorgian/noop a73347999), so a short last stretch no longer ends the night early.
    // AI-33 also opens the day cycle on a main night that starts before 20:00 and closes a 40 h gap between two
    // sleeps at local midnight (abhilashvadnala/noop e06c7a29d), so the cycle windows of affected days move.
    // AI-34 (2026-11-07, fork) removes stale detected sleep rows. Sleep rows are keyed by their detected
    // onset, so a night detected again with a moved onset (an earlier pass saw only part of the night) was
    // written beside the old row, and the two overlapping blocks read as a nap plus a short main sleep
    // (MetricsCache.deleteSupersededDetectedSleep, called after each pass's sleep upsert). Its own number
    // although AI-33 is in no release: the owner's iPhone and the testing builds already ran AI-33
    // (decisions, 2026-10-28: a testing build counts as shipped). The full rebuild detects every raw-backed
    // night again, so each one leaves only its current blocks.
    // AI-35 (2026-11-10, fork) applies the algorithm review of 2026-11-10. Its own number because the owner's
    // iPhone already runs a build carrying AI-34 (775037e4c, 2026-11-07). Four changes, one full rebuild:
    //   • Charge: every day is scored against the baselines of the nights BEFORE it
    //     (`ChargeBaselines.anchorDay(forScoredDay:)`), no longer against one baseline folded from the 21
    //     nights ending today; the window is 90 days and the spread learns faster while young
    //     (`MetricCfg.earlyHalfLifeS`). The skin-temperature deviation follows the same baselines.
    //   • Rest: each night is scored with its own need and regularity, learned from the nights before it
    //     (`Rest.inputs(forDay:nights:age:)`), and both are stored beside it (`sleep_need_min`,
    //     `sleep_consistency`); before, the stored Rest used a fixed 8 h and a neutral regularity.
    //   • Day windows: each day of a pass is cut at its own local midnight with its own UTC offset
    //     (`DailyAnalysis.localDay`), so a summer day scored in winter no longer starts at 01:00.
    // AI-35 also fills Health Connect's workouts (2026-11-11, owner): their Effort, average and peak come from the
    // strap's trace or the minute heart rate Android's import files beside each session
    // (`WorkoutHeartRateFills.fillHealthConnect`), as Apple Health's workouts get theirs; the `.workoutHeartRate` step
    // runs it over the whole history. It rides on AI-35, which is in no release or testing build yet.
    // The full rebuild re-derives every day; no stored input is rewritten.
    // AI-36 (2026-11-18, fork) fills the sessions recorded in Training. A native session is never written to
    // the `workout` table, so the recorded fill pass could not see one and no session ever got its average,
    // peak or Effort in the lists; the pass now projects the native log alongside the table
    // (`WorkoutHeartRateFills.fillRecorded`, #51). Its own number because AI-35 has since shipped: the
    // testing build of 2026-11-14 (`7b8d2d928`) carries it, which supersedes the clause above. The
    // `.workoutHeartRate` step runs the pass over the whole history, so every session already recorded or
    // imported gets its fill; no stored input is rewritten.
    // AI-37 (2026-11-21, fork) collapses the session another app copied back into the phone's health
    // store under a different sport name into NOOP's own row (`WorkoutSource.crossSportSameSession`,
    // Refs #2929). The dedup the Workouts list reads is the same one the energy model prices the day
    // from (`EnergyModelRefresh.workoutIntervals`), so a day that carried both rows was priced from
    // whichever sport came first in the list — an imported "Walking" beside the strap's own "Spazieren"
    // for one walk, 636 such pairs in the owner's history. Its own number because AI-36 has shipped: the
    // testing build of 2026-11-20 (`048b50a38`) carries it. The full rebuild re-derives every day's
    // energy from the collapsed list; no stored input is rewritten.
    // AI-38 (2026-11-25, fork) lets a deleted night block only the nights that mostly lie inside it
    // (`DismissedSleepSpans.isSuppressed`). Any overlap used to be enough, so a real night that began in a
    // deleted false one (awake in bed from 2 to 4 am, asleep after) was dropped whole (tester report,
    // 2026-11-24). Its own number because AI-37 has shipped: the testing build of 2026-11-23 (`3f392132f`)
    // carries it. The full rebuild detects every night again under the new rule; nothing the wearer entered
    // is rewritten, and a tombstone stays where it was. The same unshipped recipe carries the wearer's sleep
    // marks bounding the night they fall in (`SleepMarkBounds`, 2026-11-25): only taps stored with their time
    // from now on bound anything, so the rebuild changes no night from before.
    // AI-38 also carries Effort's day rule and resting heart rate (2026-11-25, #2438): a day counts nothing
    // below 50 % HRR, inside a workout or not, and never scores below its strongest workout
    // (`StrainScorer.LowIntensity.day`); Effort, its bouts and the filled workouts are scored against a resting
    // heart rate halfway between the night's lowest five minutes and its mean (`EffortRestingHR`), stored per
    // day as `rhr_effort`. The full rebuild scores every day and fills every workout again, and scores the
    // Effort stored on recorded and confirmed sessions again from the band (`rescoreRecordedEffort`); nothing
    // the wearer entered is rewritten.
    // AI-38 also carries the evening sofa rule (2026-11-28, DX23876/noop#60, `SleepStager` H9): a still evening
    // block that a longer night follows within three hours is held to the morning-stillness bar, so the rebuild
    // detects every night again without the sofa naps; a night the wearer edited or deleted stays as it was.
    // AI-38 also carries the body mass each day is priced at (2026-11-27): `CausalWeightResolver` decays its
    // ten-day EWMA per calendar day instead of per weigh-in, so a reading after weeks without one is taken
    // almost whole instead of moving the value by 18 % (the owner was priced at 208.7 kg for six weeks after
    // weighing 205.6). The full rebuild prices every day's `activeKcalEst` and detected workouts again with
    // that weight; no weigh-in is rewritten, and daily weigh-ins resolve exactly as before.
    // AI-39 (2026-11-28, fork, Training Load plan §8 Q20) stores each day's active minutes: minutes at 40 % of
    // the heart-rate reserve and above, inside sessions by heart rate alone and outside them only where the
    // strap counted steps in the same minute (`ActiveMinutes.day`, four `active_min_*` series under the
    // computed id). "Enough?" reads them for the WHO weekly minutes. Its own number because AI-38 has shipped:
    // the testing build of 2026-11-28 (`a4aa0ab71`) carries it. The full rebuild scores every day again, which
    // writes the four series for the whole history; no stored input is rewritten.
    // AI-39 also stages a night from heart rate when the NIGHT has no motion (written 2026-11-17 for #2890,
    // merged 2026-11-28): the gate used to count gravity across the whole 54-hour read window, so a strap
    // whose history offload stalled kept rows from the day before yesterday in the window while the night
    // itself had none, and every following night scored as nothing at all (`SleepStager.nightMotionRows`).
    // Nights that scored blank for that reason gain a heart-rate-staged night on the rebuild; a night with
    // motion of its own is untouched. It rode on AI-39, which release 13.0.0 (`v13.0.0-dx`) carries.
    // AI-40 (2026-11-30, fork, Training Load plan §9.7 Q69) prices a walk from its moderate minutes only: the cardio
    // lane's TRIMP of a walk or hike counts only the minutes whose mean heart rate reaches
    // `ActiveMinutes.moderateReserve` (40 % of the heart-rate reserve), judged minute by minute exactly as the WHO
    // minutes are (`ActiveMinutes.moderateMinutes`: the same minimum samples per minute, the same Effort resting heart
    // rate), so a stroll below that edge is light movement with no load and a brisk stretch inside the same walk still
    // counts, with no edge for the whole session. A walk without a trace, estimated from its average heart rate, is
    // no load below the edge. Every other sport prices as before; which sessions are walks is read from stable sport
    // keys (`CardioLoadPricing.isWalking`). The ledger method version moves to 3
    // (`CardioLoadPricing.cardiovascularLoadRecipeVersion`), so a row priced under the old rule is never read as a
    // current one while its heart rate remains. Its own number because AI-39 has shipped: release 13.0.0
    // (`v13.0.0-dx`, 2026-11-29) carries it. The full rebuild's `.cardioLoad` step prices every session again
    // wherever its raw heart rate remains; the weekly bands and verdicts read from those loads move with them. No
    // stored input is rewritten. A session whose heart rate is gone keeps its stored answer: the current version's
    // row when there is one, else the newest row of an earlier version, carried into version 3 unchanged (a walk
    // keeps its earlier, ungated load, since no minute of it can be judged again).
    // AI-40 also carries (2026-12-02, fork, DX23876/noop#60): an evening block the strap itself scored awake, with a longer run
    // soon after it that the strap scored asleep, is not kept as sleep, however close to the night it ends
    // (`SleepStager.bandDeniesEvening`). The full rebuild detects
    // every night again; a night the wearer edited or deleted stays as it was.
    // AI-40 also carries (2026-12-03, fork): a confirmed activity suggestion, saved with the suggestion's average
    // heart rate and no Effort, is a candidate of the recorded fill pass, which used to take only rows without heart
    // rate (`WorkoutHeartRateFills.fillRecorded`). The full rebuild's fill pass scores the Effort of every such
    // session whose band trace remains; the heart rate it was saved with is kept and no stored input is rewritten.
    // AI-40 also carries (2026-12-03, fork): the day's steps leave out the time of sessions without footfalls (a
    // swim, a ride, a row: `WorkoutCatalog.noFootfallSportNames`), whose strokes and pedalling the strap's motion
    // counter takes for steps (`DailyAnalysis.stepExclusionSpans`, `StepsCounter.stepsInWindow`). The sleep-aware
    // cycle count leaves them out too and its cache key names them, so a session imported later counts the cycle
    // again. The full rebuild scores every day's steps again; no stored input is rewritten.
    // AI-40 also carries (2026-12-03, DX23876/noop#80): a workout's own Effort asks for five minutes of heart rate
    // instead of ten (`StrainScorer.hasEnoughHeartRate`, `WorkoutHeartRateFill.minimumCoveredMinutes`). A day's
    // Effort and the cardio load keep ten. The rebuild's fill pass scores the short sessions that qualify now.
    // AI-40 also carries (2026-12-03, fork): the day before a day derived again lost its detected workouts from its
    // exercise count and Effort, because a kept day brings no detected bouts to the cycle that is counted again.
    // Such a day is now derived again with it. The full rebuild scores every affected day again.
    // AI-40 also carries (2026-12-03, contributed): a WHOOP 4.0 skin temperature is the decidegree register at
    // v24 @76 (°C = raw/10), not @72 through a per-device anchor (`skinTempCelsius`, `Whoop4SkinTemp`). Samples
    // banked from @72 before the change lie above the new plausible band (200–450) and drop out of every nightly
    // mean; nights offloaded afterwards carry @76. The full rebuild scores every night's skin temperature and
    // its deviation again from the stored samples; no stored input is rewritten, so a night that has only @72
    // samples shows no skin temperature instead of an anchored estimate.
    // AI-40 also carries (2026-12-05, DX23876/noop#90): AgeLess banks zone minutes from Health Connect workouts too,
    // and a workout slice the strap's trace does not cover takes the minute heart rate Apple Health or Health Connect
    // keeps with the session, chosen by the rule a workout's Effort uses (`WorkoutHeartRateFill.chosenTrace`).
    // AI-40 rides along because 13.1 has not been released; only testing builds carry it. The rebuild's
    // `.healthspanReset` step clears the AgeLess weeks and the daily pass banks every day with raw strap heart rate
    // again. A testing build that already ran AI-40 rebanks only the days its daily pass covers.
    // AI-40 also carries (2026-12-05, contributed): the phone's daily steps that calibrate the strap's step count, and
    // the measured VO₂max AgeLess reads, come from both phone namespaces (`PhoneHealthReads`), so an Android wearer's
    // Health Connect values count as an iPhone wearer's Apple Health values do. The full rebuild's daily pass reads
    // them; a Health Connect VO₂max reaches the `vo2max` series with the next Health Connect import.
    // AI-40 also carries (2026-12-06, fork): four core fixes that change stored derived values. An earlier bed
    // time adds its time in bed as leading wake in the reclipped stages of an edited night (`SleepWindowReclip`,
    // on Android its twin with the parity oracle rewritten); a sleep that
    // began between 6 and 8 stays the open day until its fallback midnight has passed
    // (`DayCycleResolver.activeWindow`); a reading at a filled workout's end counts in its last minute, so coverage
    // never exceeds the window (`WorkoutHeartRateFill.coverage`); a strength session's load goes to its local day
    // with the offset in force at its start (`DailyAnalysis.strengthLoadByDay`). The full rebuild scores every day
    // again; edited nights it has raw data for are staged again, the others keep the stages stored at the edit.
    // AI-40 also carries (2026-12-06, DX23876/noop community report on ryanbr/noop#2945): the WHOOP 4.0 v24 @80
    // is an optical slot-control word, not a breathing waveform, so stored WHOOP `respSample` rows no longer steer
    // sleep staging (`OuraRespScale.forScoring`). The rebuild restages every 4.0 night without them; 5/MG nights
    // never had such rows and stay identical.
    // AI-40 also carries (2026-12-06, fork): the day scan counts a day as unmoved only when every reuse miss it
    // recorded says it was derived just to bring its workouts (`DailyAnalysis.unmovedDays`), so a day that moved no
    // longer hands the day before it a stale cycle. The full rebuild derives every day again regardless.
    // AI-40 also carries (2026-12-07, fork, journal plan): the journal reads one answer per behaviour id
    // (`JournalObservations`), so an imported wording in any language counts as the behaviour it names in goals,
    // "What works for you", the body-signal notice and the coach, and a new derived table, `behaviourEffect`,
    // holds what each behaviour does to the mornings after it (`JournalEffectEngine`). The rebuild's
    // `.journalEffects` step fills the table over the whole journal after the daily step; the daily pass keeps it
    // current. The old journal rows, the dose rows, the caffeine log and the mood rows stay as they were: the
    // one-time adoption into journal events (`JournalAdoption`) is a repair of stored inputs with its own cursor.
    // AI-40 also carries (2026-12-07, fork): the sleep detector reads the wearer's phone use as wake. The app
    // records the phone's unlocks and locks (`phoneUseEvent`, GRDB v105; `PhoneUse.spans`), a night marks those
    // spans awake, and a night whose last phone use no sleep follows ends where that use began
    // (`SleepStager.applyPhoneUse`). The full rebuild scores every night again; nights from before the recording
    // began have no events and stay as they were.
    // AI-40 also carries (2026-12-08, fork, stress audit): the daily stress proxy divides the resting-HR and HRV z-sum
    // by `sqrt(2 + 2ρ)`, ρ their correlation over the same 30-night window (`StressMath.level`), because the two
    // move together and the plain sum counted one shift twice. Same order of days, calmer bands. The rebuild's
    // `.stressProxy` step rewrites every one of NOOP's own stress rows; imported WHOOP values stay as they were.
    // AI-40 also carries (2026-12-09, DX23876/noop_forge#84): on a WHOOP 4.0 day, heart-rate seconds with too few
    // R-R beats around them (`HRBeatSupport`) are left out of Effort and workout detection, and a long run of them
    // closes a detected workout instead of being bridged. The rebuild scores every 4.0 day again; days without
    // stored beats, and every 5/MG, ring or imported day, stay identical. Daytime stress reads today live.
    // Superseded (2026-12-12, DX23876/noop_forge discussion #111): a WHOOP 4.0 records no R-R while the wearer
    // moves, so the gate removed the exercise itself and a day with two hours of training scored an Effort near
    // zero. The gate is off by default (`HRBeatSupport.isEnabled`) until it is validated on rest and exercise of
    // more than one wearer; AI-40's rebuild therefore scores every day ungated, as before #84. A testing build
    // that already ran AI-40 with the gate re-derives its daily window once (`DailyAnalysis` scoringVersion 2);
    // older days it scored gated keep that value until the next recipe.
    // AI-40 also carries (2026-12-10, fork, Training Studio plan point 1): a new derived table, `athleteProfile`
    // (GRDB v117), holds the personal athlete model the Studio plans with (`AthleteModel`: estimated 1RM, strength
    // trend, volume tolerance, critical speed from GPS efforts, recovery hours, adherence), one row per day. The
    // rebuild's `.athleteModel` step computes it after the series it reads were rebuilt; the daily pass keeps it
    // current. No stored input is rewritten.
    // AI-40 also carries (2026-12-09, fork, NOOP without a strap): Effort credits each heart-rate reading of a
    // sparse-cadence stream (a watch's, median gap of four minutes or more) with up to one and a half times
    // that gap, at most ten minutes, instead of two minutes (`StrainScorer.gapCapMinutes`); every strap stream
    // keeps two minutes and scores bit-identically. An Apple Watch owns a day only while it is the active
    // device (`resolveDayOwner`), its nights are taken as the watch reports them through the provided-night
    // path, and its own days are scored into `apple-watch-noop` (`WatchParallelScoring`). The full rebuild
    // scores every day again; a strap wearer's days do not move.
    // AI-40 also carries (2026-12-10, fork): a cycle's temperature rise is "three over six" (`CycleShiftRule`)
    // instead of the first single elevated night after the period, and the cycle length comes only from logged
    // period starts. Nothing of it is stored: the cycle page, the phase, the fertile-days history, the training
    // pattern and the illness reading compute it on read from the stored nights, so no rebuild step is added.
    // AI-40 also carries (2026-12-12, fork, memory coach package 5): a new derived table, `hiddenPattern` (GRDB v119),
    // holds what the weekly search for hidden patterns found in the wearer's own history and how the days after each
    // find judged it (`HiddenPatternsPass`). The rebuild's `.hiddenPatterns` step runs it once over the rebuilt
    // series; the daily pass runs it again every seven days. No stored input is rewritten.
    // AI-40 also carries (2026-12-12, fork): the stored AgeLess weeks price with the exact age (`ExactAge`, as the
    // AgeLess page does) instead of whole years; the rebuild's `.healthspanReset` step re-derives every week. A testing
    // build that already ran AI-40 keeps its older weeks in whole years until the next recipe; the daily pass prices
    // the current weeks exactly. Accepted, like the gated Effort days above: only testers ran AI-40 before this.
    // AI-40 also carries (2026-12-12, fork, after #121): "Usually no" on a journal entry no source records makes an
    // empty day a no only on a day the wearer answered something in the journal; a day without any answer stays
    // unknown. Entries a source records keep reading every empty day as no. The rebuild's journal effects and hidden
    // patterns steps read the observations again, so no step is added.
    // AI-40 also carries (2026-12-09, fork, merged after 13.1.0 shipped AI-40): an edited or hand-added night over
    // heart rate with no motion is staged from heart rate and R-R (`EditedSleepHeal.restage`, the V2 family with no
    // gravity, as the day scan stages such a night) instead of keeping reclipped stages that call the added time
    // awake. The rebuild stages edited nights again; a store that already ran AI-40 (13.1.0 and the testing builds)
    // gets it from the heal signature (`|restage=2`), which stages every edited night in the heal window once more.
    // AI-40 also carries (2026-12-10, fork, NOOP without a strap): while a watch is the active device, a workout
    // that watch recorded with its own active energy (an Apple Health workout for the Apple Watch, a Health
    // Connect one for the Health Connect watch) prices the energy buckets the watch measured with that figure
    // instead of heart rate, pace or the sport's table (`EnergyModelRefresh.recordedWorkoutShares`), so the
    // day's training share equals the session's own figure. The existing `energyHistory` step rebuilds it; a
    // strap wearer's buckets, and a strap's history read under the watch, are priced as before.
    // AI-41 (2026-12-16, fork, plan "Topf aus Zutaten"): the journal answers food questions from the food log
    // (`JournalFoodDay`: fruit and vegetables, meat, dairy, oily fish, free sugar and the macro grams on every day,
    // fibre, processed food, the eating window and the last meal before sleep on a complete day), and a day's food
    // log counts as complete by a rule instead of a switch (`FoodDayComplete`: the day is over and 80 % of the usual
    // intake is logged; old marks still count). The rebuild writes the food answers over the whole food log
    // (`.journalFood`, before the journal effects read them) and every step that read the marks (the energy history's
    // digestion, the scale and the diet tracker read live) runs again as part of the one rebuild. AI-40 shipped in
    // 13.1.0, so this is a bump of its own.
    // AI-41 also carries (2026-12-16, fork, NOOP without a strap; both branches met unshipped on the test branch
    // 2026-12-18, so they share the one bump of this release): 13.1.0 and 13.1.1 shipped AI-40 and the watch's
    // analysis changes above were merged after them, so a store that ran AI-40 never derived them. AI-41 carries them, and three more of the same branch: only one wearable read from Apple Health or Health
    // Connect stands in for a strap (`HealthWearableSource`: the wearer's pick, else the one read last, else the
    // most measured), so a ring's and a watch's readings never mix into one night or baseline; a day only the
    // watch measured takes the platform's own calories instead of the energy model's price
    // (`EnergyModelRefresh.watchOnlyDays`, the owner's decision of 2026-12-09), and the summaries skip the
    // retired whole-day estimate stored beside it. The full rebuild scores every day again (a strap wearer's
    // days do not move) and its `energyHistory` step removes a watch-only day's model rows.
    // AI-42 (2026-12-23, DX23876/noop#134): a WHOOP 4.0 v24 record writes exactly 333, 500 or 2400 ms, with bit 0 of
    // frame byte @32 set, where it has no beat, and about one interval in ten of a night was such a stand-in on the
    // reporter's strap. They no longer reach the beats (`Whoop4RRStandIn`), so HRV, Charge, the sleep stages, the
    // rhythm page and everything else read from R-R move on a 4.0. Rows stored before are marked, never deleted,
    // where a kept frame or the same second's record shows them (`WhoopStore.repairWhoop4StandInBeats`, a legacy
    // repair); the rest stay beats. Every day is scored again by the standard rebuild. AI-41 is in no
    // release yet; the bump is its own (owner decision 2026-12-23) so a build that already ran AI-41 rebuilds too.
    // AI-42 also reads a night's skin temperature on the scale its own rows show (`skinTempFamily(of:)`) instead of
    // the registered model's, so nights from before a change between a 4.0 and a 5.0/MG get theirs back.
    public static let currentVersion = 42

    /// The first recipe whose migration is the full rebuild. Repairs of stored inputs (`LegacyRepair`) are owed by
    /// the recipe that shipped each one, before and after this.
    public static let oneRuleRecipe = 31

    /// The work every recipe bump does, in order. A step is done for one target recipe once its cursor
    /// position says so, so an interrupted rebuild resumes at the step it was in; the recipe cursor itself
    /// moves only after the last step.
    public enum RebuildStep: Int, CaseIterable, Sendable {
        /// The repairs of stored inputs a store still owes (`legacyRepairs(from:)`).
        case legacyRepairs
        /// Every AgeLess week is deleted, so the daily pass rebuilds them all from the banked inputs.
        case healthspanReset
        /// Each day's sustained workout peak over the whole raw history, which the daily step reads for the
        /// measured maximum heart rate (`MaxHeartRate.measuredLevels`).
        case workoutPeaks
        /// Every day that has raw strap data, scored again in one pass.
        case dailyHistory
        /// The Saturday-keyed weekly scores (Fitness Age, VO2max estimate, Vitality, Body Age) for every
        /// week the raw history covers.
        case weeklyScores
        /// NOOP's own stress proxy rows over the whole history; imported days are left alone.
        case stressProxy
        /// Every day that carries a daily rhythm row, scored again.
        case rhythmDays
        /// Heart rate of Apple Health and recorded workouts, computed again across the history.
        case workoutHeartRate
        /// Every cardio load priced again wherever its raw heart rate remains.
        case cardioLoad
        /// The energy history over every day with raw strap data, at least the standard refresh window.
        case energyHistory
        /// The journal's food answers over the whole food log (`JournalSources.refreshFood`, AI-41), before the
        /// journal effects read them.
        case journalFood
        /// What each journal behaviour does to the mornings after it, over the whole journal
        /// (`JournalEffectsPass`), after the daily step stored every day's scores it compares.
        case journalEffects
        /// The Training Studio's personal athlete model (`AthleteModelPass`), computed again from the stored
        /// history after every series it reads (Charge, resting heart rate, sessions) was rebuilt.
        case athleteModel
        /// Hidden patterns over the whole rebuilt history (`HiddenPatternsPass`), after the series it compares.
        case hiddenPatterns
        /// The screens' snapshot, refreshed before the recipe cursor moves.
        case publish
    }

    /// Where the rebuild for a target recipe stands: `target * 100 + next step`. Kept in its own cursor so
    /// the recipe cursor keeps meaning "fully applied".
    public static let rebuildCursor = "noopai:analysisRebuildPosition"

    /// The cursor value once `step` is done for `target`.
    public static func rebuildPosition(target: Int, after step: RebuildStep) -> Int {
        target * 100 + step.rawValue + 1
    }

    /// The first step still owed for `target`, given the stored rebuild cursor, or nil once every step is
    /// done (the position after the last step: a rebuild stopped between that write and the recipe cursor's
    /// only has the recipe cursor left to write). A position written for another target (an older bump that
    /// never finished, or none) starts the rebuild from the beginning.
    public static func firstOwedStep(target: Int, storedPosition: Int?) -> RebuildStep? {
        guard let storedPosition, storedPosition / 100 == target else { return .legacyRepairs }
        let next = storedPosition % 100
        if next > RebuildStep.allCases.last!.rawValue { return nil }
        return RebuildStep(rawValue: next) ?? .legacyRepairs
    }

    /// Repairs of stored INPUTS that older recipes shipped. They fix rows the rebuild reads, so a store that
    /// predates them still runs them first; the rebuild covers everything the other old recipes derived.
    public enum LegacyRepair: Equatable, Sendable {
        /// AI-13 to AI-15: session energy NOOP stored with Keytel, priced again by the current model.
        case workoutEnergy
        /// AI-19: Apple daily projections retained from before their repair.
        case healthProjections
        /// AI-42: WHOOP 4.0 stand-in intervals stored as beats, marked where the store can still show them.
        case whoop4StandInBeats
    }

    /// The legacy repairs a migration from `from` still owes, in order.
    public static func legacyRepairs(from: Int) -> [LegacyRepair] {
        var repairs: [LegacyRepair] = []
        if from < 15 { repairs.append(.workoutEnergy) }
        if from < 19 { repairs.append(.healthProjections) }
        if from < 42 { repairs.append(.whoop4StandInBeats) }
        return repairs
    }

    /// Days the daily step must walk so it reaches the oldest day with raw strap data: from that local day
    /// through `today`, never fewer than the standard 21. No raw data at all keeps the standard window.
    public static func rebuildDays(earliestRawDay: String?, today: String, standard: Int = 21) -> Int {
        // Day keys are calendar dates; counting them in UTC keeps a DST change from shifting the span.
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = TimeZone(identifier: "UTC")
        parser.dateFormat = "yyyy-MM-dd"
        guard let earliestRawDay, let from = parser.date(from: earliestRawDay),
              let to = parser.date(from: today) else { return standard }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let span = (utc.dateComponents([.day], from: from, to: to).day ?? 0) + 1
        return max(standard, span)
    }

    /// The recipe lineage is this fork's own: ryanbr/noop has no analysis recipe at all. Its cursor
    /// therefore lives under a fork namespace, and is shown as "AI-n", so that an upstream counter
    /// introduced later under a plain name can never be read as one of these numbers — a store carried
    /// over from upstream would otherwise look up to date and skip a rescore it still owes.
    public static let cursor = "noopai:analysisRecipeVersion"
    /// Where recipes 1–8 were stored before the rename. Read once and adopted, never written.
    public static let legacyCursor = "analysis:recipeVersion"
    /// The last recipe this fork wrote under the legacy name. A larger value there did not come from
    /// this fork and is ignored.
    public static let lastLegacyVersion = 8

    /// "AI-8": the recipe as Settings and the logs name it.
    public static func label(_ version: Int) -> String { "AI-\(version)" }

    /// The legacy cursor's value when this fork could have written it, otherwise nil.
    public static func adoptableLegacy(_ legacy: Int?) -> Int? {
        guard let legacy, (1...lastLegacyVersion).contains(legacy) else { return nil }
        return legacy
    }

    /// The stored recipe, adopting a pre-rename value into the fork-namespaced cursor the first time.
    public static func storedVersion(_ store: WhoopStore) async throws -> Int? {
        if let stored = try await store.cursor(Self.cursor) { return stored }
        guard let legacy = adoptableLegacy(try await store.cursor(legacyCursor)) else {
            return nil
        }
        try await store.setCursor(Self.cursor, legacy)
        return legacy
    }

    public enum Decision: Equatable {
        /// Existing installs predate the cursor. Trust their current rows and establish the baseline
        /// without turning an ordinary reinstall into a historical reanalysis.
        case anchorCurrent
        case upToDate
        case migrate(from: Int, to: Int)
    }

    /// `openedFromUpstream`: the store was created by upstream NOOP (see `UpstreamMigrationBridge`). It has
    /// no cursor for the same reason a pre-coordinator install has none, but its rows were NOT scored by
    /// this fork: upstream 11.6/11.7 persisted nights with sleep and no HRV or Charge. Anchoring would
    /// freeze those blanks, so it migrates from 0 instead.
    public static func decision(storedVersion: Int?, openedFromUpstream: Bool = false) -> Decision {
        guard let storedVersion else {
            return openedFromUpstream ? .migrate(from: 0, to: currentVersion) : .anchorCurrent
        }
        guard storedVersion < currentVersion else { return .upToDate }
        return .migrate(from: storedVersion, to: currentVersion)
    }
}
