# Training Studio: the evidence the planning engine rests on

Research note for the Training Studio (one weekly planner for strength, running, walking, cycling, swimming,
rowing, intervals and mobility, several ranked goals, a personal athlete model, a pre-start simulation,
periodisation, in-session autoregulation and re-planning). Written 2026-12-10 on `feature/training-studio`.

It does not repeat what `docs/fork/TRAINING_LOAD_PLAN.md` §8 and §9 already decided; it gives each decision its
numbers and evidence, names where the evidence is thinner than the decision, and says where code and evidence
disagree. Nothing here is a decision. Where a number below differs from a decided rule, the decided rule stands
until the owner changes it (§9.2 rule 6, §9.7).

## How to read this file

- **Evidence grades.** MA = systematic review with meta-analysis (or network / umbrella). RCT = randomised trial.
  Obs = observational or cohort. Expert = narrative review, consensus or practice. "Thin" means few, small or
  short studies even when the label is MA.
- **Verification.** Every citation below was checked on 2026-12-10 against PubMed (E-utilities) or Crossref:
  authors, year, journal, volume, pages and DOI or PMID. Numbers quoted from a paper were read in its abstract
  unless marked otherwise. **UNVERIFIED** marks a number that was not seen in a source during this check (it may
  well be right; it must be read in the full text before the app shows it, §9.6).
- **Engine roles.** *Hard* = a constraint the solver may not violate and the validator rejects. *Soft* = a
  weighted objective term the solver trades against others. *Display* = shown or explained, never optimised on.
  *Lab* = behind the Lab switch until the §8.3 E test rule passes.
- **Wording.** The engine finds a *feasible plan that scores well on its stated objectives*. It never calls a
  plan optimal (§9.2 rule 7). Every safety rule is said as a habit or a reason, never as injury protection.

---

## 1. Concurrent training: strength and endurance in one week

**(a) Rule for the engine**

1. Same-day pairs: when strength (especially lower-body maximal strength or power) is the higher-ranked goal,
   put the strength session first. Separate the two by **at least 3 h**; prefer **6 h or more**; the next day
   (about 24 h) is the best placement the evidence shows.
2. Separation matters most for **trained lifters** and for **explosive strength / power** goals. For untrained
   people and for hypertrophy the interference is small to absent, so same-session combination is acceptable
   when time is short.
3. Endurance dose against a strength goal: keep endurance frequency and duration moderate. A planner may prefer
   cycling, rowing or swimming over running for extra aerobic volume in a strength-priority week, as a soft
   preference only (the modality evidence is inconsistent).
4. Heavy lower-body strength stays out of the **48 h before a key run** (already `HybridWeek.clearDays = 2`).
   Mirror rule (soft): avoid a hard interval or long run in the **24 h before a heavy leg session** when strength
   is the higher goal.
5. Sex: the pooled lower-body interference appears in men, not in women (one MA; treat as uncertain, never as a
   promise either way).

**(b) Evidence strength.** MA (several, consistent on "small and conditional"), plus one RCT on hours of
separation. The modality question (running vs cycling) is inconsistent across MAs.

**(c) Sources**

- Wilson JM et al. 2012. Concurrent training: a meta-analysis examining interference of aerobic and resistance
  exercises. *J Strength Cond Res* 26:2293-307. doi:10.1519/JSC.0b013e31823a3e2d, PMID 22002517. 21 studies;
  ES hypertrophy 1.23 (strength) vs 0.85 (concurrent); strength 1.76 vs 1.44; power 0.91 vs 0.55. Running, not
  cycling, decreased hypertrophy and strength; endurance frequency (r −0.26 to −0.35) and duration (−0.29 to
  −0.75) correlated negatively with the outcomes.
- Schumann M et al. 2022. Compatibility of concurrent aerobic and strength training for skeletal muscle size and
  function: an updated systematic review and meta-analysis. *Sports Med* 52:601-612. doi:10.1007/s40279-021-01587-7,
  PMID 34757594. 43 studies; SMD maximal strength −0.06 (95% CI −0.20 to 0.09), hypertrophy −0.01, explosive
  strength −0.28 (−0.48 to −0.08). Explosive attenuation in same-session training, not when ≥3 h apart. No
  moderator effect of running vs cycling, frequency, status or age.
- Petré H et al. 2021. Development of maximal dynamic strength during concurrent resistance and endurance
  training in untrained, moderately trained, and trained individuals. *Sports Med* 51:991-1010.
  doi:10.1007/s40279-021-01426-9, PMID 33751469. Lower-body 1RM ES −0.35 in trained, −0.20 moderately trained,
  0.03 untrained; in trained: same session −0.66 vs separate sessions −0.10.
- Robineau J et al. 2016. Specific training effects of concurrent aerobic and strength exercises depend on
  recovery duration. *J Strength Cond Res* 30:672-83. doi:10.1519/JSC.0000000000000798, PMID 25546450. RCT, 58
  rugby players, 0 h vs 6 h vs 24 h: strength gains lower at 0 h; VO2peak gains higher at 24 h than 0 h or 6 h.
- Murlasits Z et al. 2018. The physiological effects of concurrent strength and endurance training sequence.
  *J Sports Sci* 36:1212-1219. doi:10.1080/02640414.2017.1364405, PMID 28783467. Strength-first: lower-body 1RM
  +3.96 kg (0.81 to 7.10); no effect of order on VO2max (+0.39 ml/kg/min, CI crosses 0).
- Eddens L et al. 2018. The role of intra-session exercise sequence in the interference effect. *Sports Med*
  48:177-188. doi:10.1007/s40279-017-0784-1, PMID 28917030. Strength-first +6.91% lower-body dynamic strength;
  no order effect on hypertrophy or VO2max.
- Lundberg TR et al. 2022. The effects of concurrent aerobic and strength training on muscle fiber hypertrophy.
  *Sports Med* 52:2391-2403. doi:10.1007/s40279-022-01688-x, PMID 35476184. Fiber hypertrophy SMD −0.23; type I
  fibers −0.81 with running, not cycling (preliminary).
- Sabag A et al. 2018. The compatibility of concurrent HIIT and resistance training for muscular strength and
  hypertrophy. *J Sports Sci* 36:2472-2483. doi:10.1080/02640414.2018.1464636, PMID 29658408. Lower-body
  strength ES −0.248; trend worse for *cycling* HIIT (−0.377) than running (−0.176): the opposite direction to
  Wilson 2012.
- Huiberts RO et al. 2024. Concurrent strength and endurance training: impact of sex and training status.
  *Sports Med* 54:485-503. doi:10.1007/s40279-023-01943-9, PMID 37847373. 59 studies; lower-body strength
  interference in males −0.43 (−0.64 to −0.22), females 0.08 (−0.34 to 0.49). Untrained people gained less VO2max
  with concurrent training.

**(d) Solver / validator / simulation**

- Hard: no heavy-legs session in the 48 h before a key run (exists). Same day: hard minimum gap of 3 h between
  a strength session and an endurance session when both are on one day *and* the strength goal ranks higher
  and is "power" or the wearer is in the advanced tier. Otherwise a soft penalty below 6 h.
- Soft: order term (strength first when strength ranks higher; endurance first when endurance ranks higher);
  modality term (small penalty on running volume above the goal's need in a strength-priority week);
  next-day separation preferred over same day.
- Simulation: no interference "percent". It may say which rule placed a session ("kept apart so the lift comes
  first").

**(e) Must not claim** that separating sessions "prevents losing gains"; that cycling "does not interfere";
that women are immune to interference.

**(f) Conflicts.** `HybridWeek` (`Packages/StrandTraining/Sources/StrandTraining/HybridWeek.swift:36`,
`:44`) checks only heavy legs before key runs on whole weekdays; it has no same-day hours, no order and no
reverse rule (hard run before heavy legs). Not a conflict with §9.7 Q73, a gap the Studio should close.

---

## 2. Endurance intensity distribution

**(a) Rule for the engine**

1. Default distribution for everyone: **pyramidal** (most time easy, less at threshold, least above it).
   Polarised is offered for trained athletes and in the last 8 to 12 weeks before a race; threshold-heavy
   ("focused") weeks are acceptable for low-volume recreational people.
2. Easy share, by weekly endurance time (NOOP's proposal from the evidence, see (f)):
   - under about 3 h a week: at least **65 to 70 %** easy, at most 2 hard sessions;
   - 3 to 6 h: at least **75 to 80 %** easy;
   - over 6 h: at least **80 %** easy.
3. Count by **time in zone**, not by session label, when HR or pace data exist; fall back to session label.
4. Easy upper boundary: about **80 % of critical speed** (the first threshold sits at 82.3 % CS on average,
   95 % CI 81.1 to 83.6) or the app's HR easy zone; Daniels easy pace (59 to 74 % VDOT) remains the pace source
   where only a VDOT anchor exists.

**(b) Evidence strength.** MA and network MA, mostly trained athletes, short interventions (≤12 weeks), small
samples; observational large-data for marathoners. The superiority of polarised training is small, inconsistent
and level-dependent.

**(c) Sources**

- Seiler KS, Kjerland GØ 2006. Quantifying training intensity distribution in elite endurance athletes. *Scand J
  Med Sci Sports* 16:49-56. doi:10.1111/j.1600-0838.2004.00418.x, PMID 16430681.
- Seiler S 2010. What is best practice for training intensity and duration distribution in endurance athletes?
  *Int J Sports Physiol Perform* 5:276-91. doi:10.1123/ijspp.5.3.276, PMID 20861519. (Expert; source of the
  "about 80 % easy" description in elite athletes.)
- Stöggl T, Sperlich B 2014. Polarized training has greater impact on key endurance variables than threshold,
  high intensity, or high volume training. *Front Physiol* 5:33. doi:10.3389/fphys.2014.00033, PMID 24550842.
  (RCT, 9 weeks, trained athletes.)
- Rosenblat MA et al. 2019. Polarized vs. threshold training intensity distribution on endurance sport
  performance. *J Strength Cond Res* 33:3491-3500. doi:10.1519/JSC.0000000000002618, PMID 29863593. 3 RCTs in the
  MA; time trial ES −0.66 (−1.17 to −0.15) favouring polarised over threshold.
- Rosenblat MA et al. 2025. Which training intensity distribution intervention will produce the greatest
  improvements in VO2max? A network meta-analysis. *Sports Med* 55:655-673. doi:10.1007/s40279-024-02149-3,
  PMID 39888556. 13 studies, 348 athletes; polarised vs pyramidal: VO2max SMD −0.06, TT −0.05 (no difference);
  competitive athletes may gain more VO2max with polarised, **recreational athletes more with pyramidal**.
- Silva Oliveira P et al. 2024. Comparison of polarized versus other types of endurance training intensity
  distribution. *Sports Med* 54:2071-2095. doi:10.1007/s40279-024-02034-z, PMID 38717713. VO2peak SMD 0.24
  (0.01 to 0.48) for polarised, only in interventions <12 weeks and highly trained athletes; no difference for
  time trial, time to exhaustion or threshold speed.
- Casado A et al. 2022. Training periodization, methods, intensity distribution, and volume in highly trained and
  elite distance runners. *Int J Sports Physiol Perform* 17:820-833. doi:10.1123/ijspp.2021-0435, PMID 35418513.
  Elites train pyramidal in preparation, shift towards polarised in competition; hard-easy day pattern.
- Muniz-Pumares D et al. 2025. The training intensity distribution of marathon runners across performance
  levels. *Sports Med* 55:1023-1035. doi:10.1007/s40279-024-02137-7, PMID 39616560. 45 ± 26 km/week; pyramidal
  in >80 % of the fastest; faster runners add volume in zone 1.
- Muñoz I et al. 2014. Does polarized training improve performance in recreational runners? *Int J Sports
  Physiol Perform* 9:265-72. doi:10.1123/ijspp.2012-0350, PMID 23752040. 10 km improved 5.0 % vs 3.6 %, not
  significant overall.
- Festa L et al. 2019. Effects of different training intensity distribution in recreational runners. *Front
  Sports Act Living* 1:70. doi:10.3389/fspor.2019.00070, PMID 33344993. "Focused" (more threshold) training gave
  similar gains to polarised with 17 % less training time.
- Hunter B et al. 2024. The relationship between the moderate-heavy boundary and critical speed in running.
  *Int J Sports Physiol Perform* 19:963-972. doi:10.1123/ijspp.2024-0101, PMID 39048094. 26 studies, 527
  runners: first threshold at 82.3 % CS (81.1 to 83.6); 80.6 % in slower, 84.2 % in faster runners.

**(d) Solver / validator / simulation.** Soft objective: distance of the planned distribution from the goal's
target band (penalty grows below the floor). Hard: never more hard sessions than the tier allows (1 on up to 3
endurance days, 2 on 4 or more, as `RunWeekPlanner` already does), never two hard endurance sessions on
consecutive days. Simulation shows the planned split in minutes per zone.

**(e) Must not claim** that polarised training is "the scientific best" or that 80/20 "maximises" fitness.
Say "most of your time easy, a little hard; this is how most endurance athletes train".

**(f) Conflicts.** §9.3 Q37 and `RunWeekPlanner.easyFloor = 0.80` (`RunWeekPlanner.swift:65`, enforced at
`:148-155`) apply 80 % to every leisure runner. For people with under 3 h a week the evidence base for an 80 %
floor is thin (it comes from high-volume athletes) and two network MAs point to pyramidal or focused training
working as well or better for recreational people. The Studio could keep 80 % as the leisure default and let the
optimiser relax it to about 70 % for very low weekly time; that needs an owner decision. The code counts long
runs as easy by label (`:159-165`), a session-goal method, which over-counts easy time when the long run drifts
above the easy zone.

---

## 3. Safe progression of running volume; the "10 % rule" and ACWR

**(a) Rule for the engine**

1. The one rule with a direct evidence signal: **no single run longer than 110 % of the longest run in the last
   30 days** (in time for beginners, with a floor after a long break). This is the existing
   `LadderProgress.singleSessionCap` / `RunWeekPlanner.sessionCeiling`.
2. Weekly growth of about 10 % (ceiling 20 %) stays as a **habit**, said as "we grow slowly", never as protection.
   The only weekly threshold with any signal is **over 30 % across two weeks** (exploratory).
3. No ACWR band (0.8 to 1.3, "sweet spot") as a gate, colour or verdict.
4. A lighter week every 3rd (beginners) or 4th week remains practice, not evidence.

**(b) Evidence strength.** One RCT (null for the 10 % rule); two cohorts (one large, 2025); a systematic review
calling the overall evidence very limited; methodological critiques of ACWR; one 2025 MA on ACWR whose included
studies are mostly team sports with high heterogeneity.

**(c) Sources**

- Buist I et al. 2008. No effect of a graded training program on the number of running-related injuries in novice
  runners: a randomized controlled trial. *Am J Sports Med* 36:33-9. doi:10.1177/0363546507307505, PMID 17940147.
  532 novices; graded 13-week programme following the 10 % rule: 20.8 % injured vs 20.3 % with a standard
  8-week programme.
- Nielsen RØ et al. 2014. Excessive progression in weekly running distance and risk of running-related injuries.
  *J Orthop Sports Phys Ther* 44:739-47. doi:10.2519/jospt.2014.5164, PMID 25155475. 874 novices; no overall
  difference; distance-related injuries HR 1.59 (0.96 to 2.66) for >30 % progression over 2 weeks vs <10 %.
- Schuster Brandt Frandsen J et al. 2025. How much running is too much? Identifying high-risk running sessions in a
  5200-person cohort study. *Br J Sports Med* 59:1203-1210. doi:10.1136/bjsports-2024-109380, PMID 40623829. A
  single session >10 to 30 % longer than the longest run in 30 days: HRR 1.64 (1.31 to 2.05); 30 to 100 %: 1.52;
  >100 %: 2.28. ACWR: *negative* dose-response. Week-to-week ratio: no relationship.
- Damsted C et al. 2018. Is there evidence for an association between changes in training load and
  running-related injuries? *Int J Sports Phys Ther* 13:931-942. PMID 30534459. "Very limited evidence."
- Impellizzeri FM et al. 2020. Acute:chronic workload ratio: conceptual issues and fundamental pitfalls. *Int J
  Sports Physiol Perform* 15:907-913. doi:10.1123/ijspp.2019-0864, PMID 32502973.
- Impellizzeri FM et al. 2021. What role do chronic workloads play in the acute to chronic workload ratio? Time to
  dismiss ACWR and its underlying theory. *Sports Med* 51:581-592. doi:10.1007/s40279-020-01378-6, PMID 33332011.
- Lolli L et al. 2019. Mathematical coupling causes spurious correlation within the conventional acute-to-chronic
  workload ratio calculations. *Br J Sports Med* 53:921-922. doi:10.1136/bjsports-2017-098110, PMID 29101104.
- Qin W et al. 2025. Acute to chronic workload ratio (ACWR) for predicting sports injury risk: a systematic review
  and meta-analysis. *BMC Sports Sci Med Rehabil* 17:285. doi:10.1186/s13102-025-01332-x, PMID 41029871. 22
  single-arm cohorts; authors themselves advise caution because of heterogeneity and calculation differences.
  (This is the "2025 ACWR meta-analysis" `TrainingStatus.swift:15` refers to.)

**(d) Solver / validator / simulation.** Hard: the 110 % single-session cap (validator rejects a plan that
breaks it, also for walks above an hour and for long rides, where it is a NOOP extrapolation and must be labelled
so). Soft: weekly growth near 10 %, penalty above 20 %. Display: "longest run so far, this plan goes up to n
minutes". Simulation: may show the weekly curve; never an injury-risk number.

**(e) Must not claim** "the 10 % rule prevents injury", "your ACWR is in the safe zone", any personal injury
probability, or that following the plan keeps the wearer injury-free.

**(f) Conflicts.** None with §9.7 Q75, which already reads the evidence this way. Code matches:
`RunWeekPlanner.swift:57-60`, `LadderPlan.swift:202-204`, ACWR bands refused in `TrainingLoad.swift:63`. One
note: `RunWeekPlanner.weeklyCeiling = 1.20` (`:59`) has no source at all; the evidence's only weekly signal sits
at 30 % over two weeks. Keeping 20 % is a conservative habit, fine as long as it is worded as one.

---

## 4. Tapering

**(a) Rule for the engine**

1. Duration by event: 5 to 10 km about **7 to 10 days**; half marathon **10 to 14 days**; marathon and long
   events **14 to 21 days**; a strength peak (test day, meet) about **7 days** after the last heavy volume.
2. Volume: cut **41 to 60 %** of the pre-taper volume, progressively (exponential or stepwise), not abruptly.
3. Intensity: **keep it** (hard sessions stay, shorter). Frequency: keep it near normal (≥ about 80 % of usual
   days; UNVERIFIED as a number, practice from Mujika & Padilla 2003).
4. A taper works better after a period of higher load; without one, expect a smaller effect.

**(b) Evidence strength.** MA (Bosquet 2007, 27 studies, competitive athletes; Wang 2023, 14 studies, endurance);
modelling studies (elite swimmers); one large observational study of recreational marathoners. Strength taper:
expert review.

**(c) Sources**

- Bosquet L et al. 2007. Effects of tapering on performance: a meta-analysis. *Med Sci Sports Exerc*
  39:1358-65. doi:10.1249/mss.0b013e31806010e0, PMID 17762369. 2-week taper ES 0.59; volume −41 to 60 % ES 0.72;
  intensity and frequency unchanged.
- Wang Z et al. 2023. Effects of tapering on performance in endurance athletes. *PLoS One* 18:e0282838.
  doi:10.1371/journal.pone.0282838, PMID 37163550. TT SMD −0.45; volume −41 to 60 %, ≤21 days, progressive or
  step; larger effect after pre-taper overload.
- Mujika I, Padilla S 2003. Scientific bases for precompetition tapering strategies. *Med Sci Sports Exerc*
  35:1182-7. doi:10.1249/01.MSS.0000074448.73931.11, PMID 12840640. (Expert.)
- Mujika I et al. 1996. Modeled responses to training and taper in competitive swimmers. *Med Sci Sports Exerc*
  28:251-8. doi:10.1097/00005768-199602000-00015, PMID 8775162. Gains of 2.9 and 3.2 % in two tapers came from
  reduced fatigue; "fitness" did not drop.
- Thomas L, Mujika I, Busso T 2008. A model study of optimal training reduction during pre-event taper in elite
  swimmers. *J Sports Sci* 26:643-52. doi:10.1080/02640410701716782, PMID 18344135. After overload the best
  modelled taper was longer (22 ± 13 vs 16 ± 10 days): taper length depends on what came before.
- Smyth B, Lawlor A 2021. Longer disciplined tapers improve marathon performance for recreational runners. *Front
  Sports Act Living* 3:735220. doi:10.3389/fspor.2021.735220, PMID 34651125. >158,000 runners; strict 3-week taper
  associated with a median 5 min 32 s (2.6 %) faster finish than a minimal taper (observational).
- Travis SK et al. 2020. Tapering and peaking maximal strength for powerlifting performance: a review. *Sports
  (Basel)* 8(9):125. doi:10.3390/sports8090125, PMID 32917000. (Expert; source for a roughly one-week strength
  taper with maintained intensity; exact numbers UNVERIFIED here.)

**(d) Solver / validator / simulation.** Hard (when a race date exists): taper weeks keep intensity sessions
(shortened) and reduce volume into the 41 to 60 % band by race week. Soft: taper length by distance. Strength in
a running taper follows the run taper (exists). Simulation shows the taper as a fatigue-drop description, not a
predicted finish-time gain.

**(e) Must not claim** a percentage gain from the taper ("2 to 3 % faster") or that the taper is "optimal".

**(f) Conflicts.** `RunWeekPlanner.taperShares` 70 % / 50 % (`RunWeekPlanner.swift:67`) gives a two-week taper
whose average reduction is about 40 %, at the bottom edge of the evidence band, and the same two weeks for every
distance. For the marathon the evidence (Smyth 2021, Wang 2023, Thomas 2008) supports up to three weeks. Suggest
a distance-dependent taper (e.g. marathon 80 % / 65 % / 45 %, 5 to 10 km one week at about 60 %); these exact
shares are NOOP proposals. `RunWeekPlanner.phase` (`:70-79`) hard-codes taper = 1 week before race week.

---

## 5. Maintenance doses

**(a) Rule for the engine.** When a goal is ranked "keep" (or a lane is deprioritised by a higher goal):

- **Endurance (VO2max):** keep intensity; frequency can fall to **2 sessions a week**, or session length by
  **one to two thirds** (to as little as 13 to 26 min), for at least 15 weeks. Long-duration endurance needs
  more than 13 min sessions. Lowering intensity by a third loses VO2max.
- **Strength and muscle (adults under about 60):** **1 session a week, 1 set per exercise**, at the same relative
  load, for up to 32 weeks. **Older adults:** about **2 sessions a week, 2 to 3 sets** per exercise to keep muscle
  size.
- After stopping entirely, strength declines measurably and more in people over 65 (dose-response with time).

**(b) Evidence strength.** Narrative review built on small RCTs (Hickson n = 12 to 13; Bickel n = 70); MA for
detraining.

**(c) Sources**

- Spiering BA et al. 2021. Maintaining physical performance: the minimal dose of exercise needed to preserve
  endurance and strength over time. *J Strength Cond Res* 35:1449-1458. doi:10.1519/JSC.0000000000003964, PMID
  33629972. (Expert review; the numbers in (a).)
- Hickson RC, Rosenkoetter MA 1981. Reduced training frequencies and maintenance of increased aerobic power. *Med
  Sci Sports Exerc* 13:13-6. PMID 7219129. 6 → 4 or 2 days/week at the same intensity kept VO2max for 15 weeks.
- Hickson RC et al. 1982. Reduced training duration effects on aerobic power, endurance, and cardiac growth. *J
  Appl Physiol* 53:225-9. doi:10.1152/jappl.1982.53.1.225, PMID 6214534. 40 → 26 or 13 min/day kept VO2max;
  long-term endurance fell 10 % in the 13-min group.
- Hickson RC et al. 1985. Reduced training intensities and loss of aerobic power, endurance, and cardiac growth.
  *J Appl Physiol* 58:492-9. doi:10.1152/jappl.1985.58.2.492, PMID 3156841. A one-third intensity cut did not
  keep VO2max; long-term endurance fell 21 % (one third) and 30 % (two thirds).
- Bickel CS et al. 2011. Exercise dosing to retain resistance training adaptations in young and older adults.
  *Med Sci Sports Exerc* 43:1177-87. doi:10.1249/MSS.0b013e318207c15d, PMID 21131862. One-ninth of the dose kept
  hypertrophy in the young, not the old.
- Bosquet L et al. 2013. Effect of training cessation on muscular performance: a meta-analysis. *Scand J Med Sci
  Sports* 23:e140-9. doi:10.1111/sms.12047, PMID 23347054. Maximal force SMD −0.46; larger in >65 years.

**(d) Solver / validator / simulation.** The maintenance dose is the **lower bound** a lower-ranked goal keeps
(hard floor for any goal marked "keep"; soft for goals marked "nice to have"). The solver must not trade the
intensity of a maintenance session away to save time; it may cut its length or frequency. Simulation states
"holds your level" with the study duration as the horizon ("shown for up to about 15 weeks").

**(e) Must not claim** that maintenance "guarantees" no loss, or extrapolate beyond the studied durations
(15 weeks endurance, 32 weeks strength).

**(f) Conflicts.** None. `BlockProgression.deloadSetShare = 0.55` (`BlockProgression.swift:69`) and the
re-entry week's 60 % (`ProgressionEngine.swift:76`) are both above the maintenance floor, so they are safe.

---

## 6. Strength volume, frequency, rep ranges and RIR autoregulation

**(a) Rule for the engine**

1. **Count hard sets** (sets ending within about 4 RIR) per muscle per week; **indirect sets count 0.5** (the
   "fractional" method fitted best in Pelland 2026; already the app's rule, Q8).
2. **Hypertrophy goal:** at least **10 hard sets per muscle per week**; **12 to 20** for trained people; more
   still adds a little with clearly diminishing returns. Beginners grow on less (6 to 10).
3. **Strength goal:** returns diminish faster with volume and grow with **frequency**: train each main lift or
   pattern **2 to 3 times a week**, about **4 to 10 hard sets per pattern per week**, at **≥ 80 % 1RM** (1 to 6
   reps) for a large part of the work.
4. **Frequency for hypertrophy** is a free choice once weekly volume is equal (≥ 2 per muscle as default for
   spreading sets, not because it grows more).
5. **Load range:** hypertrophy is similar from about 30 % to 85 % 1RM when sets are taken near failure; strength
   needs heavy loads. Default rep ranges: strength 1 to 6, hypertrophy 6 to 15 (up to 30 on isolation work).
6. **Proximity to failure:** strength does not need failure (similar gains across a wide RIR range);
   hypertrophy improves somewhat closer to failure but training to momentary failure is not superior to
   stopping short. Targets: strength RIR 1 to 3; hypertrophy RIR 0 to 3, last set of an isolation exercise may go
   to 0. Failure costs 24 to 48 h more recovery (topic 10).
7. **RIR self-reports are biased by about one rep** (people underpredict reps left), less so close to failure and
   in sets of ≤ 12 reps. The engine reads RIR as ±1.
8. **Load from RIR:** load = e1RM / (1 + (reps + RIR) / 30) (Epley inverse, the app's existing formula), only for
   reps + RIR ≤ 12.

**(b) Evidence strength.** MA and meta-regression (dose-response); network MA (Currier 2023); an ACSM position
stand (2026, overview of 137 reviews). RIR accuracy: MA with high heterogeneity. RIR scale itself: validation
study.

**(c) Sources**

- Schoenfeld BJ, Ogborn D, Krieger JW 2017. Dose-response relationship between weekly resistance training volume
  and increases in muscle mass. *J Sports Sci* 35:1073-1082. doi:10.1080/02640414.2016.1210197, PMID 27433992.
  Each extra weekly set +0.37 % gain; ≥10 sets/muscle trended best.
- Pelland JC et al. 2026 (online 2025-12-04). The resistance training dose response: meta-regressions exploring
  the effects of weekly volume and frequency on muscle hypertrophy and strength gain. *Sports Med* 56:481-505.
  doi:10.1007/s40279-025-02344-w, PMID 41343037. 67 studies, 2058 participants; volume raises both outcomes with
  diminishing returns, much more pronounced for strength; frequency matters for strength, negligibly for
  hypertrophy; fractional counting (indirect = 0.5) best. Point estimates at given set counts: UNVERIFIED (full
  text not accessible during this check).
- Baz-Valle E et al. 2022. A systematic review of the effects of different resistance training volumes on muscle
  hypertrophy. *J Hum Kinet* 81:199-210. doi:10.2478/hukin-2022-0017, PMID 35291645. Trained men: 12 to 20 sets
  per muscle per week; >20 not better except triceps.
- Ralston GW et al. 2017. The effect of weekly set volume on strength gain: a meta-analysis. *Sports Med*
  47:2585-2601. doi:10.1007/s40279-017-0762-7, PMID 28755103. Medium and high weekly sets beat low (<5) for
  strength, small difference (ES 0.15 to 0.18).
- Schoenfeld BJ, Grgic J, Krieger J 2019. How many times per week should a muscle be trained to maximize muscle
  hypertrophy? *J Sports Sci* 37:1286-1295. doi:10.1080/02640414.2018.1555906, PMID 30558493. Volume-equated: no
  frequency effect.
- Grgic J et al. 2018. Effect of resistance training frequency on gains in muscular strength. *Sports Med*
  48:1207-1220. doi:10.1007/s40279-018-0872-x, PMID 29470825. ES 0.74 / 0.82 / 0.93 / 1.08 for 1 / 2 / 3 / 4+ per
  week; volume-equated not significant.
- Schoenfeld BJ et al. 2016. Effects of resistance training frequency on measures of muscle hypertrophy. *Sports
  Med* 46:1689-1697. doi:10.1007/s40279-016-0543-8, PMID 27102172.
- Currier BS et al. 2023. Resistance training prescription for muscle strength and hypertrophy in healthy adults:
  a systematic review and Bayesian network meta-analysis. *Br J Sports Med* 57:1211-1220.
  doi:10.1136/bjsports-2023-106807, PMID 37414459. 178 strength / 119 hypertrophy studies; highest-ranked for
  strength: >80 % 1RM, multiset, 3×/week; for hypertrophy: multiset, 2×/week; all prescriptions beat control.
- Currier BS et al. 2026. American College of Sports Medicine Position Stand. Resistance training prescription
  for muscle function, hypertrophy and physical performance in healthy adults. *Med Sci Sports Exerc* 58:851-872.
  doi:10.1249/MSS.0000000000003897, PMID 41843416. Strength: ≥80 % 1RM, full range, 2 to 3 sets, early in the
  session, ≥2 sessions/week. Hypertrophy: ≥10 sets/week. Training to momentary fatigue, set structure and
  periodisation did not consistently change outcomes. *(Replaces the 2009 ACSM progression stand; new since the
  §9 research.)*
- Lopez P et al. 2021. Resistance training load effects on muscle hypertrophy and strength gain. *Med Sci Sports
  Exerc* 53:1206-1216. doi:10.1249/MSS.0000000000002585, PMID 33433148. Hypertrophy load-independent to failure;
  strength better with high (≤8RM) and moderate (9 to 15RM) than low loads.
- Schoenfeld BJ et al. 2021. Loading recommendations for muscle strength, hypertrophy, and local endurance: a
  re-examination of the repetition continuum. *Sports (Basel)* 9:32. doi:10.3390/sports9020032, PMID 33671664.
- Refalo MC et al. 2023. Influence of resistance training proximity-to-failure on skeletal muscle hypertrophy.
  *Sports Med* 53:649-665. doi:10.1007/s40279-022-01784-y, PMID 36334240. Failure vs non-failure ES 0.19 (0.00 to
  0.37), momentary failure 0.12 (ns).
- Robinson ZP et al. 2024. Exploring the dose-response relationship between estimated resistance training
  proximity to failure, strength gain, and muscle hypertrophy. *Sports Med* 54:2209-2231.
  doi:10.1007/s40279-024-02069-2, PMID 38970765. Strength: no RIR relationship; hypertrophy rises closer to
  failure (exploratory).
- Halperin I et al. 2022. Accuracy in predicting repetitions to task failure in resistance exercise. *Sports
  Med* 52:377-390. doi:10.1007/s40279-021-01559-x, PMID 34542869. Underprediction 0.95 reps (0.17 to 1.73),
  I² 98 %; better close to failure and ≤12 reps.
- Zourdos MC et al. 2016. Novel resistance training-specific rating of perceived exertion scale measuring
  repetitions in reserve. *J Strength Cond Res* 30:267-75. doi:10.1519/JSC.0000000000001049, PMID 26049792.
  RPE 10 = 0 RIR, RPE 9 = 1 RIR; velocity correlates with RPE (r −0.88 experienced, −0.77 novices).
- Helms ER et al. 2016. Application of the repetitions in reserve-based rating of perceived exertion scale for
  resistance training. *Strength Cond J* 38:42-49. doi:10.1519/SSC.0000000000000218, PMID 27531969. (Expert;
  RPE-to-%1RM charts.)
- Larsen S et al. 2021. Effects of subjective and objective autoregulation methods for intensity and volume on
  enhancing maximal strength. *PeerJ* 9:e10663. doi:10.7717/peerj.10663, PMID 33520457. (SR; autoregulation at
  least as good as fixed loading; detail not re-read.)

**(d) Solver / validator / simulation.** Soft: weekly hard sets per muscle inside the goal band (penalty below
the floor larger than above the ceiling); per-session hard sets per muscle ≤ about 10 (NOOP choice, spreads
volume, no source for a hard per-session ceiling). Hard: the time budget (`VolumeTargets.weeklyCeiling`).
In-session autoregulation: if reported RIR is ≥ 2 below target on the first work set, offer −5 % load; ≥ 2
above, offer +2.5 to 5 % (NOOP step choices); never silently (§9.2 rule 4). Simulation shows sets per muscle
against the band, never a predicted muscle gain.

**(e) Must not claim** a predicted gain in muscle size or kg; that "more sets is always better"; that a given RIR
is "the optimal proximity to failure"; precision in RIR better than ±1 rep.

**(f) Conflicts.** `VolumeTargets.range` (`VolumeTargets.swift:15-17`) uses one band per experience level for
every goal. The evidence separates goals: a strength-priority plan needs fewer sets per muscle but more frequency
per lift; a hypertrophy plan ≥10 sets from the intermediate level up. Suggest a goal axis next to the experience
axis (strength 4 to 10 per pattern; hypertrophy beginner 6 to 10, intermediate 10 to 16, advanced 12 to 20). The
effort weight `1 − RIR/5` (`TrainingModels.swift:152-153`) matches the hard-set definition (RIR ≥ 5 counts 0).
`BlockProgression` RIR 3 → 1 across a block (`BlockProgression.swift:21-22`) is inside the evidence.

---

## 7. Critical speed / critical power and D′ / W′

**(a) Rule for the engine**

1. **Model:** 2-parameter. Running: linear distance-time, d = CS · t + D′ (fit by least squares; equivalent to
   the hyperbolic speed-time form). Cycling / rowing with power: P = W′/t + CP.
2. **Minimum data:** **3 maximal efforts** lasting **2 to 15 min** (best spread, e.g. about 3, 7 and 12 min, or
   1200 / 2400 / 3600 m), recovery ≥ 30 min if done on one day. Reject efforts under 2 min (anaerobic dominance)
   or over about 15 min (the 2-parameter model biases CS low).
3. **From ordinary GPS runs:** take the best 3-, 7- and 12-min segments (or best 400 / 800 / 1000 / 1500 /
   3000 / 5000 m) of the last **6 to 8 weeks**, grade-adjusted. CS from habitual data agrees with a time trial
   (r = 0.67) and predicts marathon time (R ≈ 0.69, error ≈ 8 %); **D′ from habitual data does not** agree and
   must not be used for prescription. If the best segments were not hard (end HR below about 90 % HRmax or
   rating < 7/10), mark CS as a **lower bound** ("at least").
4. **Fit quality gate:** at least 3 points, R² ≥ 0.99 on the distance-time line (Smyth reports 0.9999 on good
   data), standard error of CS ≤ 2 % and of D′ ≤ 10 % (common practice in the CP literature; UNVERIFIED as fixed
   thresholds). Otherwise no CS.
5. **Use:** CS is the heavy-severe boundary. Easy ≤ about 80 % CS; threshold work 90 to 100 % CS; intervals
   above CS at 105 to 120 % CS with rep durations chosen so each rep uses ≤ about 60 to 80 % of D′ (NOOP choice)
   and recovery below CS. W′/D′ balance during intervals: Skiba 2 model, τ = 546 · e^(−0.01·(CP − P_rec)) + 316 s
   (cycling; running by analogy, unvalidated); it under-predicts recovery speed in elite cyclists. Use W′ balance
   only for live display in the Lab.
6. **Recalibration:** every 6 to 8 weeks from new best efforts, or a single-visit test (3 runs, 30 min apart).

**(b) Evidence strength.** Physiology and validation studies (expert reviews, laboratory and field validity
studies, small n); large observational datasets for CS from training data. No RCT that CS-based prescription
improves outcomes over other methods.

**(c) Sources**

- Jones AM, Vanhatalo A 2017. The 'critical power' concept: applications to sports performance with a focus on
  intermittent high-intensity exercise. *Sports Med* 47(Suppl 1):65-78. doi:10.1007/s40279-017-0688-0, PMID
  28332113.
- Poole DC et al. 2016. Critical power: an important fatigue threshold in exercise physiology. *Med Sci Sports
  Exerc* 48:2320-2334. doi:10.1249/MSS.0000000000000939, PMID 27031742.
- Jones AM et al. 2010. Critical power: implications for determination of VO2max and exercise tolerance. *Med Sci
  Sports Exerc* 42:1876-90. doi:10.1249/MSS.0b013e3181d9cf7f, PMID 20195180.
- Muniz-Pumares D et al. 2019. Methodological approaches and related challenges associated with the
  determination of critical power and curvature constant. *J Strength Cond Res* 33:584-596.
  doi:10.1519/JSC.0000000000002977, PMID 30531413. Duration, number and recovery of trials and the model choice
  change CP and W′; the 3-min all-out test may overestimate CP.
- Smyth B, Muniz-Pumares D 2020. Calculation of critical speed from raw training data in recreational marathon
  runners. *Med Sci Sports Exerc* 52:2637-2645. doi:10.1249/MSS.0000000000002412, PMID 32472926. >25,000 runners;
  best 400 to 5000 m in training; linear distance-time R = 0.9999; marathon at 84.8 ± 13.6 % CS (93 % for 2.5 h
  finishers, 79 % for 6 h); first half > 94 % CS predicted slowing > 25 %.
- Hunter B et al. 2023. Remote determination of critical speed and critical power in recreational runners. *Int
  J Sports Physiol Perform* 18:1449-1456. doi:10.1123/ijspp.2023-0276, PMID 37888148. 23 runners, 6 weeks of
  habitual data vs time trials vs 3-min all-out: CS not different (3.44 / 3.42 / 3.76 m/s), r = 0.669; D′
  limited agreement.
- Galbraith A et al. 2014. A single-visit field test of critical speed. *Int J Sports Physiol Perform* 9:931-5.
  doi:10.1123/ijspp.2013-0507, PMID 24622815. 3600 / 2400 / 1200 m, 30-min rest; CS typical error 0.14 m/s, CV
  0.4 %; D′ CV 13 % and uncorrelated with treadmill D′.
- Karsten B et al. 2015. Validity and reliability of critical power field testing. *Eur J Appl Physiol*
  115:197-204. doi:10.1007/s00421-014-3001-z, PMID 25260244. Field CP (also from training data) SEE 4.5 to
  5.8 %, CV 2.4 to 6.5 %.
- Karsten B et al. 2017. Comparison of inter-trial recovery times for the determination of critical power and W′
  in cycling. *J Sports Sci* 35:1420-1425. doi:10.1080/02640414.2016.1215500, PMID 27531664.
- Pettitt RW et al. 2012. 3-min all-out exercise test for running. *Int J Sports Med* 33:426-431.
  doi:10.1055/s-0031-1299749 (Crossref).
- Nixon RJ et al. 2021. Steady-state VO2 above MLSS: critical speed better represents maximal metabolic steady
  state in well-trained runners. *Eur J Appl Physiol* 121:3133-3144. doi:10.1007/s00421-021-04780-8, PMID 34351531.
- Skiba PF et al. 2012. Modeling the expenditure and reconstitution of work capacity above critical power. *Med
  Sci Sports Exerc* 44:1526-32. doi:10.1249/MSS.0b013e3182517a80, PMID 22382171. (The τ formula above is quoted
  from a secondary source, the trackeR package documentation; the abstract confirms exponential reconstitution
  with τ depending on recovery power below CP.)
- Bartram JC et al. 2018. Accuracy of W′ recovery kinetics in high performance cyclists. *Int J Sports Physiol
  Perform* 13:724-728. doi:10.1123/ijspp.2017-0034, PMID 29035607. Elite cyclists recovered faster than Skiba 2
  predicts (bias −112 s).
- Kirby BS et al. 2021. Interaction of exercise bioenergetics with pacing behavior predicts track distance running
  performance. *J Appl Physiol* 131:1532-1542. doi:10.1152/japplphysiol.00223.2021, PMID 34617823.
- Smyth B et al. 2022. Decoupling of internal and external workload during a marathon: an analysis of durability
  in 82,303 recreational runners. *Sports Med* 52:2283-2295. doi:10.1007/s40279-022-01680-5, PMID 35511416.

**(d) Solver / validator / simulation.** CS is a candidate **second anchor** beside `RunAnchor` (VDOT, Riegel):
Lab first, then a cross-check that widens the prediction range when the two disagree. Hard: no interval
prescription from D′ estimated from habitual data. Soft: pace targets of easy runs ≤ 80 % CS. Simulation may
show pace zones from CS with its error band.

**(e) Must not claim** that CS from training data is a "measurement"; that a predicted time will be run; that
W′ balance shows "how much is left in the tank" outside the Lab.

**(f) Conflicts.** `RunAnchor` (§9.3 Q35/Q40) uses whole GPS runs as efforts ("the whole run counts as the
effort", `RunAnchor.swift` header) and Riegel limits 3.5 to 230 min (`:64-65`). Whole easy runs give a VDOT that
is a lower bound, the same problem CS has; the best-segment method of Hunter 2023 and Smyth 2020 is the
documented way to extract efforts from ordinary runs. Anchor age 42 days (`RunAnchor.swift:62`) fits the 6 to
8 week windows these studies used. No conflict with §9 decisions; CS is an addition.

---

## 8. Banister impulse-response (fitness-fatigue) model

**(a) Rule for the engine**

1. Model: p(t) = p₀ + k₁ Σ w(s) e^(−(t−s)/τ₁) − k₂ Σ w(s) e^(−(t−s)/τ₂).
2. Typical values used as population defaults: τ₁ (fitness) **about 40 to 50 days**, τ₂ (fatigue) **about 7 to
   15 days**, k₂ > k₁ (commonly 1.5 to 3 times; UNVERIFIED as a range). Hellard 2006 fitted elite swimmers with
   bootstrap 95 % CIs of **38 (17 to 59) days** and **19 (6 to 32) days** for the main fitness and fatigue
   constants: the individual uncertainty spans a factor of three.
3. **Fitting needs** frequent maximal or criterion performances (studies used 1 to 5 tests a week over a season)
   and many weeks of load; parameters are ill-conditioned (strongly correlated) and change over time and with
   load (fatigue grows non-linearly with daily load).
4. Therefore the engine **does not fit k₁, k₂, τ₁, τ₂ per person** and **does not predict performance** from
   them. It keeps the fixed-τ EWMA (42 / 7 days) as a *description of load*, in the load's own units.
5. Sex: the only published sex-specific Banister numbers are the **TRIMP weighting** (men 0.64·e^(1.92x), women
   0.86·e^(1.67x), x = fraction of HR reserve). No sex-specific τ or k values were found: **unknown**.

**(b) Evidence strength.** Modelling studies with very small n (2 to 18 athletes), plus critiques. Good as a
concept; weak as an individual predictor.

**(c) Sources**

- Calvert TW, Banister EW, Savage MV, Bach T 1976. A systems model of the effects of training on physical
  performance. *IEEE Trans Syst Man Cybern* SMC-6:94-102. doi:10.1109/TSMC.1976.5409179 (Crossref). (The 1975
  *Aust J Sports Med* paper could not be verified: UNVERIFIED.)
- Morton RH, Fitz-Clarke JR, Banister EW 1990. Modeling human performance in running. *J Appl Physiol*
  69:1171-7. doi:10.1152/jappl.1990.69.3.1171, PMID 2246166. (The sex-specific TRIMP coefficients are cited to
  this paper in `StrainScorer.swift:26-27`; the coefficients themselves were not visible in the abstract.)
- Busso T et al. 1997. Modeling of adaptations to physical training by using a recursive least squares
  algorithm. *J Appl Physiol* 82:1685-93. doi:10.1152/jappl.1997.82.5.1685, PMID 9134920. Time-varying parameters
  fit better (r² 0.88 vs 0.67 to 0.68).
- Busso T 2003. Variable dose-response relationship between exercise training and performance. *Med Sci Sports
  Exerc* 35:1188-95. doi:10.1249/01.MSS.0000074465.13621.37, PMID 12840641. Fatigue depends on load; inverted-U
  between daily load and performance.
- Hellard P et al. 2006. Assessing the limitations of the Banister model in monitoring training. *J Sports Sci*
  24:509-20. doi:10.1080/02640410500244697, PMID 16608765. R² 0.79 but wide CIs and highly correlated
  parameters, "making their interpretation worthless".
- Clarke DC, Skiba PF 2013. Rationale and resources for teaching the mathematical modeling of athletic training
  and performance. *Adv Physiol Educ* 37:134-52. doi:10.1152/advan.00078.2011, PMID 23728131.
- Imbach F et al. 2022. The use of fitness-fatigue models for sport performance modelling: conceptual issues and
  contributions from machine-learning. *Sports Med Open* 8:29. doi:10.1186/s40798-022-00426-x, PMID 35239054.
- Vermeire K et al. 2022. The fitness-fatigue model: what's in the numbers? *Int J Sports Physiol Perform*
  17:810-813. doi:10.1123/ijspp.2021-0494, PMID 35320776. Parameters depend on starting values, technique and
  load input; avoid general constants.
- Mujika 1996 and Thomas 2008 (topic 4) are the fitted taper applications.

**(d) Solver / validator / simulation.** The **pre-start simulation** must not be a fitted Banister forecast. It
can simulate what is deterministic: planned load per lane in its own units against the wearer's usual (EWMA
42/7), time budget, spacing rules, taper shape, and the "kept apart" rules. Any fitness / fatigue curve is
labelled as a load description ("how your recent load is built up"), with no y-axis in performance units. A
fitted model may exist in the Lab for people with frequent test data (e.g. ≥ 1 criterion performance a week for
≥ 12 weeks; NOOP threshold), shown with its bootstrap range.

**(e) Must not claim** "your form on race day will be X", "peak fitness on date Y", or that TSB > 0 means ready.

**(f) Conflicts.** None with code: `TrainingLoadEngine` (`TrainingLoadEngine.swift:30-31`) already uses 42 / 7
days as EWMA horizons and says it is not TRIMP-scaled performance. The risk is in the Studio design: the brief's
"pre-start simulation" and "personal athlete model" invite a fitted Banister forecast that the evidence cannot
support per person.

---

## 9. Periodisation models

**(a) Rule for the engine**

| Who / goal | Model the engine proposes | Why |
|---|---|---|
| Strength, beginner | Linear (add load each session) | Gains come from any progression; simplest wins (§9.3 Q20). |
| Strength, intermediate or advanced | Undulating (daily or weekly: heavy / medium / light days) | Volume-equated MA favours undulating for 1RM in trained people. |
| Hypertrophy, any level | Any; keep weekly hard sets in band | No hypertrophy difference between models. |
| Power | Undulating with a heavy and a fast day; separated from endurance (topic 1) | Inference from strength data; thin. |
| Endurance, recreational | Traditional base → build → peak, pyramidal; lighter week every 3rd/4th | Casado 2022 pattern; practice. |
| Endurance, trained (≥ 6 h/week) with a race | Optional HIT blocks (1 week with 4 to 5 HIT sessions, then 3 weeks with 1) | Block periodisation small benefit in trained cyclists. |
| Conjugate | Not offered as a model | No controlled evidence. |

Deload: **on need**, not on a calendar (already decided): about **40 to 50 % fewer sets for one week**, load
kept. A deload every 4 to 8 weeks is coach practice, not evidence.

**(b) Evidence strength.** MA for strength models (short studies, mostly untrained, many with methodological
problems); MA of 6 studies for endurance blocks; Delphi consensus for deloads; one RCT on deload.

**(c) Sources**

- Williams TD et al. 2017. Comparison of periodized and non-periodized resistance training on maximal strength.
  *Sports Med* 47:2083-2100. doi:10.1007/s40279-017-0734-y, PMID 28497285. ES 0.43 (0.27 to 0.58); undulating
  more favourable; larger in untrained.
- Moesgaard L et al. 2022. Effects of periodization on strength and muscle hypertrophy in volume-equated
  resistance training programs. *Sports Med* 52:1647-1666. doi:10.1007/s40279-021-01636-1, PMID 35044672.
  Periodised > non-periodised for 1RM (ES 0.31); no hypertrophy difference; undulating > linear in trained
  (0.61), not untrained (0.06).
- Grgic J et al. 2017. Effects of linear and daily undulating periodized resistance training programs on
  measures of muscle hypertrophy. *PeerJ* 5:e3695. doi:10.7717/peerj.3695, PMID 28848690. d = −0.02.
- Harries SK et al. 2015. Systematic review and meta-analysis of linear and undulating periodized resistance
  training programs on muscular strength. *J Strength Cond Res* 29:1113-25. doi:10.1519/JSC.0000000000000712, PMID
  25268290. No difference.
- Currier 2026 ACSM position stand (topic 6): periodisation did not consistently change outcomes.
- Rønnestad BR et al. 2014. Block periodization of high-intensity aerobic intervals provides superior training
  effects in trained cyclists. *Scand J Med Sci Sports* 24:34-42. doi:10.1111/j.1600-0838.2012.01485.x, PMID
  22646668. 4 weeks; VO2max +4.6 % with blocks vs no change.
- Mølmen KS et al. 2019. Block periodization of endurance training: a systematic review and meta-analysis. *Open
  Access J Sports Med* 10:145-160. doi:10.2147/OAJSM.S180408, PMID 31802956. VO2max SMD 0.40 (0.02 to 0.79), Wmax
  0.28.
- Kiely J 2012. Periodization paradigms in the 21st century: evidence-led or tradition-driven? *Int J Sports
  Physiol Perform* 7:242-50. doi:10.1123/ijspp.7.3.242, PMID 22356774.
- Afonso J et al. 2017. Is empirical research on periodization trustworthy? *J Sports Sci Med* 16:27-34. PMID
  28344448.
- Bell L et al. 2023. Integrating deloading into strength and physique sports training programmes: an
  international Delphi consensus approach. *Sports Med Open* 9:87. doi:10.1186/s40798-023-00633-0, PMID 37730925.
  (Expert consensus; its exact frequencies not re-read: UNVERIFIED.)
- Coleman M et al. 2024. Gaining more from doing less? The effects of a one-week deload period during supervised
  resistance training on muscular adaptations. *PeerJ* 12:e16777. doi:10.7717/peerj.16777, PMID 38274324. (RCT;
  findings not re-read: UNVERIFIED.)

**(d) Solver / validator / simulation.** The model is a **template choice** that shapes the soft objectives
(which days are heavy, how the RIR target moves), not a constraint. Validator: never two "heavy" lower-body days
back to back (exists, `PlanReview.swift:179`). Simulation labels phases descriptively (Q7).

**(e) Must not claim** that one model is "the best", or that periodisation "prevents plateaus" or "overtraining".

**(f) Conflicts.** None with §9.3 Q20. Note the ACSM 2026 stand (newer than §9) did not find periodisation
consistently useful, which supports keeping the model choice soft.

---

## 10. Recovery time after session types

**(a) Rule for the engine.** Minimum spacing before the *same tissue* is loaded hard again (planning floors,
not recovery percentages, §9.5):

| Session | Typical time course | Engine floor before next hard use of the same system |
|---|---|---|
| Easy run / easy ride (below first threshold) | Autonomic recovery < 24 h (minutes in highly trained) | none (daily allowed) |
| Threshold session | Autonomic 24 to 48 h | 24 h before next hard endurance; 48 h preferred |
| Intervals / HIIT | Autonomic ≥ 48 h; neuromuscular after a HIIT block about 72 h | 48 h before next hard endurance |
| Heavy lower-body strength, not to failure | Contractility back by about 33 h (3RM loads); full neuromuscular up to 48 to 72 h | 48 h before next heavy legs or key run |
| Heavy strength to failure | Adds 24 to 48 h (CMJ down to 48 h) | 72 h |
| Upper-body strength | Same mechanisms; separate muscles may train next day | 48 h same muscles |
| Long run (≥ 90 min) | Muscle damage markers; NOOP extrapolation from marathon data | 48 h before next hard run |
| Marathon / race | CK normal by 144 h, LDH by 192 h | 7 days easy only, then 1 week return |

Individual variation is large: after the same unaccustomed eccentric bout, strength fell to 82 %, 61 % or
42 % of baseline in low, moderate and high responders (n = 286); repeat bouts damage much less (repeated-bout
effect). The engine adapts the floors per person only from the wearer's own reports (soreness, "joint hurts",
performance drop), not from HRV.

**(b) Evidence strength.** Small laboratory studies (n ≈ 10 to 22), one review with pooled analysis (autonomic),
one large cluster analysis (variation).

**(c) Sources**

- Stanley J, Peake JM, Buchheit M 2013. Cardiac parasympathetic reactivation following exercise: implications for
  training prescription. *Sports Med* 43:1259-77. doi:10.1007/s40279-013-0083-4, PMID 23912805. Up to 24 h low,
  24 to 48 h threshold, ≥ 48 h high intensity; faster in fitter people.
- Seiler S, Haugen O, Kuffel E 2007. Autonomic recovery after exercise in trained athletes: intensity and duration
  effects. *Med Sci Sports Exerc* 39:1366-73. doi:10.1249/mss.0b013e318060f17d, PMID 17762370. Below VT1 up to
  120 min: HRV back in 5 to 10 min; threshold or above: about 30 min in highly trained, ≥ 90 min in trained.
- Thomas K et al. 2018. Neuromuscular fatigue and recovery after heavy resistance, jump, and sprint training.
  *Med Sci Sports Exerc* 50:2526-2535. doi:10.1249/MSS.0000000000001733, PMID 30067591. 10 × 5 squats at 80 %:
  resolved by 72 h; sprint 72 h; jumps 48 h.
- Raastad T, Hallén J 2000. Recovery of skeletal muscle contractility after high- and moderate-intensity strength
  exercise. *Eur J Appl Physiol* 82:206-14. doi:10.1007/s004210050673, PMID 10929214. Back by 33 h (3RM loads),
  3 h (70 % loads).
- Morán-Navarro R et al. 2017. Time course of recovery following resistance training leading or not to failure.
  *Eur J Appl Physiol* 117:2387-2399. doi:10.1007/s00421-017-3725-7, PMID 28965198. Failure slows recovery up to
  24 to 48 h.
- Pareja-Blanco F et al. 2017. Acute and delayed response to resistance exercise leading or not leading to muscle
  failure. *Clin Physiol Funct Imaging* 37:630-639. doi:10.1111/cpf.12348, PMID 26970332. CMJ reduced up to 48 h
  after 3 × 12 [12].
- Wiewelhove T et al. 2015. Markers for routine assessment of fatigue and recovery in male and female team sport
  athletes during high-intensity interval training. *PLoS One* 10:e0139801. doi:10.1371/journal.pone.0139801, PMID
  26444557. Back to baseline 72 h after a 6-day HIIT block; no blood or soreness marker tracked it well.
- Bernat-Adell MD et al. 2021. Recovery of inflammation, cardiac, and muscle damage biomarkers after running a
  marathon. *J Strength Cond Res* 35:626-632. doi:10.1519/JSC.0000000000003167, PMID 31045685.
- Damas F et al. 2016. Susceptibility to exercise-induced muscle damage: a cluster analysis with a large sample.
  *Int J Sports Med* 37:633-40. doi:10.1055/s-0042-100281, PMID 27116346.
- McHugh MP 2003. Recent advances in the understanding of the repeated bout effect. *Scand J Med Sci Sports*
  13:88-97. doi:10.1034/j.1600-0838.2003.02477.x, PMID 12641640.

**(d) Solver / validator / simulation.** Hard floors as in the table for "same system" pairs; soft preference for
the longer value. Re-planning after a reported soreness or a failure-heavy session extends the floor by 24 h for
that muscle group (offer). Display: the body map "recently trained" (Q8), no percentages.

**(e) Must not claim** "muscles 80 % recovered", "fully recovered", or that HRV shows muscle recovery (Stanley
2013 notes autonomic recovery does not coincide with neuromuscular recovery).

**(f) Conflicts.** `HybridWeek.clearDays = 2` (48 h) is at the lower end for heavy legs taken near failure (72 h
in Thomas 2018 and with failure). Suggest 72 h when the session's planned RIR is 0 or the tier is advanced.

---

## 11. Minimum effective dose and the WHO floor

**(a) Rule for the engine**

1. Health floor (adults, 18+): **150 to 300 min moderate** or **75 to 150 min vigorous** aerobic activity a week
   (vigorous counts double), plus **muscle strengthening on ≥ 2 days**; 65+ add balance and functional strength on
   ≥ 3 days (WHO 2020; already the "genug" floor, §8.3 B).
2. Most of the risk difference lies between 0 and 150 min a week; "some is better than none" (Garcia 2023).
   One or two sessions a week reaching the total ("weekend warrior") associate with similar mortality to spreading
   them out.
3. Strength for health: about **30 to 60 min a week** of muscle-strengthening activity has the largest
   association; more is not associated with further benefit (J-shape).
4. Busy-person week (NOOP template, from the above): **2 × 30 min** full-body (one leg-press or squat pattern,
   one pull, one push, about 2 to 3 hard sets each, 6 to 15 reps near failure; ≥ 4 sets per muscle per week) plus
   **75 min vigorous or 150 min moderate** spread over any number of days, intervals allowed as vigorous minutes.
5. Trained lifters keep gaining 1RM with **one set of 6 to 12 reps at 70 to 85 % 1RM, 2 to 3×/week, to
   failure**, for 8 to 12 weeks (small, but significant).

**(b) Evidence strength.** WHO guideline (systematic evidence reviews), MA of cohorts (association, not cause),
MA of small trials for the strength minimum.

**(c) Sources**

- Bull FC et al. 2020. World Health Organization 2020 guidelines on physical activity and sedentary behaviour.
  *Br J Sports Med* 54:1451-1462. doi:10.1136/bjsports-2020-102955, PMID 33239350.
- Garcia L et al. 2023. Non-occupational physical activity and risk of cardiovascular disease, cancer and
  mortality outcomes: a dose-response meta-analysis of large prospective studies. *Br J Sports Med* 57:979-989.
  doi:10.1136/bjsports-2022-105669, PMID 36854652. 94 cohorts, > 30 million people; largest differences between 0
  and 8.75 mMET-h/week (= 150 min moderate); all-cause RR at that level 0.69. (The often-quoted figure for half
  the recommended dose was not seen: UNVERIFIED.)
- Momma H et al. 2022. Muscle-strengthening activities are associated with lower risk and mortality in major
  non-communicable diseases. *Br J Sports Med* 56:755-763. doi:10.1136/bjsports-2021-105061, PMID 35228201. 10 to
  17 % lower risk; J-shape, maximum at about 30 to 60 min/week.
- O'Donovan G et al. 2017. Association of "weekend warrior" and other leisure time physical activity patterns with
  risks for all-cause, cardiovascular disease, and cancer mortality. *JAMA Intern Med* 177:335-342.
  doi:10.1001/jamainternmed.2016.8014, PMID 28097313. HR 0.70 weekend warrior vs 0.65 regularly active vs inactive.
- Iversen VM et al. 2021. No time to lift? Designing time-efficient training programs for strength and
  hypertrophy. *Sports Med* 51:2079-2095. doi:10.1007/s40279-021-01490-1, PMID 34125411. ≥ 4 sets per muscle per
  week, 6 to 15 RM; leg press, pull, push; supersets etc. halve time.
- Androulakis-Korakakis P et al. 2020. The minimum effective training dose required to increase 1RM strength in
  resistance-trained men. *Sports Med* 50:751-765. doi:10.1007/s40279-019-01236-0, PMID 31797219. +12.1 kg overall
  1RM.

**(d) Solver / validator / simulation.** WHO minutes and 2 strength days are a **hard floor for a health goal**
and a soft floor for all other goals (never removed by another goal). Busy-person mode: the solver minimises
time subject to the floor. Simulation reports "meets the WHO recommendation" or "n minutes short".

**(e) Must not claim** mortality or disease reduction for the wearer ("lowers your risk by 31 %"); cohort
associations are not individual effects. "Recommended by the WHO" is the allowed wording.

**(f) Conflicts.** None. §8.3 B and `ActiveMinutes.moderateReserve = 0.40` / `vigorousReserve = 0.60`
(`TrainingGuidance.swift:305-307`) implement the floor; the 40 % / 60 % HR-reserve edges match ACSM's moderate and
vigorous bands (not re-verified here). The §9.3 Q23 "Minimum 2 × 30 Minuten" template matches (4).

---

## 12. Adherence

**(a) Rule for the engine**

1. **Offer choices, small in number:** 2 to 4 options at decision points (which session today, which day,
   swap). Choice raises intrinsic motivation; letting people pick which planned workout to do each day produced
   at least equal strength gains in a small RCT.
2. **Same time slot each week:** propose a consistent time window per session type (the wearer's usual time
   from history). Consistency (> 50 % of sessions in one window) associated with more activity.
3. **If-then plans** ("If it is Tuesday 18:00, then I go to the gym; if it rains, then the bike indoors"):
   optional last step (Q72).
4. **Expect habit to take months:** median about 66 days, range 18 to 254, to automaticity; the engine keeps
   the plan stable for at least 8 weeks before proposing structural changes (unless the wearer asks).
5. **Self-selected intensity** inside a range rather than a single fixed number for easy and moderate work
   (affect-based model; supports ranges and "talk test").
6. **Autonomy-supportive wording** (§9.2 rule 4, §9.3 Q17): reasons, no pressure, no streaks.

**(b) Evidence strength.** MA for implementation intentions and choice (mostly outside exercise or short-term);
MA for self-determination theory in health (correlational); observational for timing; one small RCT (n = 16) for
flexible periodisation; a theoretical model for self-paced exercise.

**(c) Sources**

- Gollwitzer PM, Sheeran P 2006. Implementation intentions and goal achievement: a meta-analysis of effects and
  processes. *Adv Exp Soc Psychol* 38:69-119. doi:10.1016/S0065-2601(06)38002-1 (Crossref). (Overall effect
  d ≈ 0.65 across domains: UNVERIFIED in this check.)
- Bélanger-Gravel A, Godin G, Amireault S 2013. A meta-analytic review of the effect of implementation intentions
  on physical activity. *Health Psychol Rev* 7:23-54. doi:10.1080/17437199.2011.560095 (Crossref). (Effect size for
  physical activity: UNVERIFIED.)
- Lally P et al. 2010. How are habits formed: modelling habit formation in the real world. *Eur J Soc Psychol*
  40:998-1009. doi:10.1002/ejsp.674 (Crossref; issue 2010, online 2009). 66 days (18 to 254), 96 people; the upper
  end is an extrapolation beyond the 84-day study.
- Schumacher LM et al. 2021. Sustaining regular exercise during weight loss maintenance: the role of consistent
  exercise timing. *J Phys Act Health* 18:1253-1260. doi:10.1123/jpah.2021-0135, PMID 34391207.
- Patall EA, Cooper H, Robinson JC 2008. The effects of choice on intrinsic motivation and related outcomes: a
  meta-analysis. *Psychol Bull* 134:270-300. doi:10.1037/0033-2909.134.2.270, PMID 18298272. 41 studies; stronger
  with 2 to 4 successive choices.
- Ng JY et al. 2012. Self-determination theory applied to health contexts: a meta-analysis. *Perspect Psychol
  Sci* 7:325-40. doi:10.1177/1745691612447309, PMID 26168470.
- Teixeira PJ et al. 2012. Exercise, physical activity, and self-determination theory: a systematic review. *Int
  J Behav Nutr Phys Act* 9:78. doi:10.1186/1479-5868-9-78, PMID 22726453.
- McNamara JM, Stearne DJ 2010. Flexible nonlinear periodization in a beginner college weight training class. *J
  Strength Cond Res* 24:17-22. doi:10.1519/JSC.0b013e3181bc177b, PMID 20042923. Choosing the day's workout: leg
  press +62 kg vs +16 kg (n = 16).
- Williams DM 2008. Exercise, affect, and adherence: an integrated model and a case for self-paced exercise. *J
  Sport Exerc Psychol* 30:471-96. doi:10.1123/jsep.30.5.471, PMID 18971508.
- Linke SE, Gallo LC, Norman GJ 2011. Attrition and adherence rates of sustained vs. intermittent exercise
  interventions. *Ann Behav Med* 42:197-209. doi:10.1007/s12160-011-9279-8 (Crossref). (Rates not re-read.)

**(d) Solver / validator / simulation.** Soft objective: **plan stability** (penalty for moving a session away
from the wearer's habitual slot or changing the weekly pattern) and **choice slack** (keep 1 to 2 alternative
sessions per day feasible so the wearer can swap). Re-planning prefers the smallest change. Adherence enters the
simulation as a planning assumption ("you usually do about n of m planned sessions"), used to size the plan,
never as a judgement.

**(e) Must not claim** that if-then plans or a schedule "make you stick with it"; never count missed sessions
(§9.2 rule 5).

**(f) Conflicts.** None. Fits §9.2 rules 4 and 5, Q63, Q72.

---

## 13. Female athletes and the menstrual cycle

**(a) Rule for the engine.** No cycle-phase planning for strength (decided, §9.5) and none for endurance either:
the evidence does not support phase-based prescription. Allowed: (1) symptom-based day swaps the wearer reports
("heavy period day: swap to easy"), which are ordinary adjustments; (2) the RED-S safety rule (exists); (3) the
illness-signal correction (Q70). Concurrent-training rules apply equally; the one MA suggesting less lower-body
interference in women is not used to loosen rules.

**(b) Evidence strength.** MA (low-quality evidence per GRADE), umbrella review, one well-controlled
mechanistic study; the pro-follicular-training view rests on a narrative review of small trials.

**(c) Sources**

- McNulty KL et al. 2020. The effects of menstrual cycle phase on exercise performance in eumenorrheic women: a
  systematic review and meta-analysis. *Sports Med* 50:1813-1827. doi:10.1007/s40279-020-01319-3, PMID 32661839.
  Trivial reduction in the early follicular phase (ES −0.06, CrI −0.16 to 0.04); evidence quality low.
- Colenso-Semple LM et al. 2023. Current evidence shows no influence of women's menstrual cycle phase on acute
  strength performance or adaptations to resistance exercise training. *Front Sports Act Living* 5:1054542.
  doi:10.3389/fspor.2023.1054542, PMID 37033884. (Umbrella review.)
- Colenso-Semple LM et al. 2025. Menstrual cycle phase does not influence muscle protein synthesis or whole-body
  myofibrillar proteolysis in response to resistance exercise. *J Physiol* 603:1109-1121. doi:10.1113/JP287342,
  PMID 39630025.
- Kissow J et al. 2022. Effects of follicular and luteal phase-based menstrual cycle resistance training on
  muscle strength and mass. *Sports Med* 52:2813-2819. doi:10.1007/s40279-022-01679-y, PMID 35471634. (Narrative;
  the counter-view, small trials.)
- Elliott-Sale KJ et al. 2020. The effects of oral contraceptives on exercise performance in women. *Sports Med*
  50:1785-1812. doi:10.1007/s40279-020-01317-5, PMID 32666247.
- Elliott-Sale KJ et al. 2021. Methodological considerations for studies in sport and exercise science with women
  as participants. *Sports Med* 51:843-861. doi:10.1007/s40279-021-01435-8 (Crossref).
- Roberts BM, Nuckols G, Krieger JW 2020. Sex differences in resistance training: a systematic review and
  meta-analysis. *J Strength Cond Res* 34:1448-1460. doi:10.1519/JSC.0000000000003521, PMID 32218059. (Similar
  relative hypertrophy; detail not re-read.)
- Huiberts 2024 (topic 1).

**(d) Solver / validator / simulation.** No cycle input to the solver. Symptom reports are inputs like any
"how was yesterday" answer. Display only: the cycle page may explain why a session felt harder.

**(e) Must not claim** that any phase is better for building strength or for hard sessions; never assume a
28-day cycle (§9.3 Paket 6).

**(f) Conflicts.** None; the evidence confirms §9.5.

---

## 14. Field tests for recalibration

**(a) Rule for the engine**

| Quantity | Test | Error / reliability | How often |
|---|---|---|---|
| VO2max (walkers) | Rockport 1-mile walk (time, end HR, age, weight, sex) | r = 0.92 to 0.93, SEE about 0.33 L/min | every 6 to 8 weeks (Q78) |
| VO2max (runners) | 12-min run (Cooper) | original r about 0.90 (UNVERIFIED in this check) | every 6 to 8 weeks |
| Critical speed | 3 runs on one day, 1200 / 2400 / 3600 m, 30 min rest; or best 3 / 7 / 12-min segments in 6 weeks | CS CV 0.4 %, TE 0.14 m/s; D′ CV 13 % | every 6 to 8 weeks |
| 3-min all-out | End speed ≈ CS | may overestimate CS | not preferred |
| Cycling threshold | 20-min test × 0.95 ("FTP") | concept validity questioned; warm-up dependent | Lab only |
| Strength | e1RM from a set of ≤ 10 (best 3 to 5) reps; Epley w·(1 + r/30) or Brzycki w·36/(37 − r) | 1RM test-retest median CV 4.2 % (0.5 to 12.1 %); prediction worsens above 10 reps | every session (passive), tested 1RM optional every block |

Change worth reporting: above the test's own noise (for 1RM about 1.5 to 2 × the CV, i.e. ≥ 6 to 8 %; for CS
≥ 1 to 2 %; NOOP thresholds following Hopkins' smallest-change logic, matches §9.7 Q75).

**(b) Evidence strength.** Validation studies (Kline n = 343; Cooper n = 115 in the original, UNVERIFIED count);
SR of 1RM reliability (32 studies); regression study for e1RM (n = 70).

**(c) Sources**

- Kline GM et al. 1987. Estimation of VO2max from a one-mile track walk, gender, age, and body weight. *Med Sci
  Sports Exerc* 19:253-9. PMID 3600239. r = 0.93, SEE 0.325 L/min; cross-validation r = 0.92, SEE 0.355.
- Cooper KH 1968. A means of assessing maximal oxygen intake: correlation between field and treadmill testing.
  *JAMA* 203:201-4. PMID 5694044.
- Galbraith 2014, Hunter 2023, Pettitt 2012, Muniz-Pumares 2019 (topic 7).
- Burnley M, Doust JH, Vanhatalo A 2006. A 3-min all-out test to determine peak oxygen uptake and the maximal
  steady state. *Med Sci Sports Exerc* 38:1995-2003. doi:10.1249/01.mss.0000232024.06114.a6, PMID 17095935.
- Borszcz FK et al. 2018. Functional threshold power in cyclists: validity of the concept and physiological
  responses. *Int J Sports Med* 39:737-742. doi:10.1055/s-0044-101546, PMID 29801189.
- Tramontin AF et al. 2022. Functional threshold power estimated from a 20-minute time-trial test is
  warm-up-dependent. *Int J Sports Med* 43:411-417. doi:10.1055/a-1524-2312, PMID 34749416.
- McGehee JC et al. 2005. A comparison of methods for estimating the lactate threshold. *J Strength Cond Res*
  19:553-8. doi:10.1519/15444.1, PMID 16095403.
- Reynolds JM, Gordon TJ, Robergs RA 2006. Prediction of one repetition maximum strength from multiple
  repetition maximum testing and anthropometry. *J Strength Cond Res* 20:584-92. doi:10.1519/R-15304.1, PMID
  16937972. Load falls non-linearly with reps; 5RM predicts best; "no more than 10 repetitions" advised.
- LeSuer DA et al. 1997. The accuracy of prediction equations for estimating 1-RM performance in the bench press,
  squat, and deadlift. *J Strength Cond Res* 11:211-213. doi:10.1519/00124278-199711000-00001 (Crossref).
- Brzycki M 1993. Strength testing: predicting a one-rep max from reps-to-fatigue. *J Phys Educ Recreat Dance*
  64:88-90. doi:10.1080/07303084.1993.10606684 (Crossref).
- Epley B 1985. *Poundage chart*. Boyd Epley Workout, Lincoln NE (book; no DOI; cited as in the existing code).
- Grgic J et al. 2020. Test-retest reliability of the one-repetition maximum (1RM) strength assessment. *Sports
  Med Open* 6:31. doi:10.1186/s40798-020-00260-z, PMID 32681399. Median ICC 0.97, median CV 4.2 %.
- Hopkins WG 2000. Measures of reliability in sports medicine and science. *Sports Med* 30:1-15.
  doi:10.2165/00007256-200030010-00001, PMID 10907753.

**(d) Solver / validator / simulation.** Tests are scheduled as soft "offers" in easy weeks, never in taper or
the 48 h before a key session; safety layer blocks them (Q67, Q74). Recalibration updates anchors; anchors only
make paces faster after a new test (Q39).

**(e) Must not claim** "your VO2max is X" from a field test without "estimated"; never present e1RM as a
measured max.

**(f) Conflicts.** `LiftMetrics.oneRepMaxRepCeiling = 12` (`LiftMetrics.swift:88`) is above Reynolds 2006's
advice of ≤ 10 reps; Halperin 2022 also found RIR accuracy worse above 12. Suggest 10 for *anchors and goals*
(the plan's numbers), keep 12 for the display trend. Epley and Brzycki agree exactly at 10 reps (both × 1.333)
and diverge beyond, so the choice of formula matters less than the ceiling.

---

## 15. Course: distance, height, climbs, ground

Topics 15 to 21 belong to `Packages/StrandTraining/Sources/StrandTraining/Endurance/`. Their citations were checked on
2026-12-22 against Europe PMC, PubMed or Crossref; numbers were read in the abstract, or in the full text where that is
said.

**(a) Rule.** The wearer's own GPX only (G5). Points outside the valid range, the 0,0 fix and lone jumps are dropped
(the importer's rules), distance is the haversine on 6,371 km. The course is resampled every 25 m (longer courses
coarser, at most 8000 samples), heights get a median of three and a moving mean of ±40 m, gradients gpx.studio's 50 m
window. Ascent counts a turn after 3 m. Up to 20 % missing height is filled in, more means "no height": climbs and
cycling times are then refused, a running time is given for a flat course and says so. A climb is found by adding up
height gained beyond a 2 % slope; it ends when that sum has fallen by 10 m (cycling) or 5 m (running). Cycling climbs
count from 500 m, 3 % and length × gradient above 3500; categories from length (m) × gradient (%): 8000 → 4, 16000 → 3,
32000 → 2, 64000 → 1, 80000 → beyond category. Running hills are named by gradient alone (5, 10, 15 %). Ground:
the runner rates a stretch; uneven +6 %, technical +15 %, very technical +30 % time. No rating, no surcharge (G11).

**(b) Evidence strength.** None in the study sense. Categories are a platform convention, the rest is engineering
(NOOP) and the ground surcharges are assumptions.

**(c) Sources**

- Strava support, "Climb Categorization" (support.strava.com/hc/en-us/articles/216917057) and Garmin's owner manuals,
  "Climb Categories": the same thresholds in both.
- navigo (`totorototo/navigo`, MIT): the qualification of a climb. gpx.studio (MIT): gradient window.
- ai-running-coach (`mmornati/ai-running-coach`, MIT): order of size of the ground surcharges, its own assumptions.

**(d) Use.** Race page, pacing, `EnduranceRace.demand` for the planner.

**(e) Must not claim** an official category, a height for a file that has none, or that unrated ground is easy.

**(f) Conflicts.** The importer's `ascentM` counts every rise above 1 m between two points, a course counts turns above
3 m of smoothed height. A recorded run and its course can therefore show different ascents; the page should show the
course's.

---

## 16. Cycling: speed from power and back

**(a) Rule.** Weight on the slope, rolling resistance, bearings, air, 97.6 % efficiency, acceleration of rider and
wheels; air density from height and temperature; wind at body height 0.59 of the 10 m wind. Corners at 25° lean, braking
0.25 g, at most 70 km/h, less grip off asphalt and in rain. Below 3 km/h the bike is pushed. Drag area 0.45 upright,
0.35 hoods, 0.31 drops, 0.25 aero bars for 75 kg, scaled with body mass^0.762. Rolling resistance 0.004 asphalt, 0.006
rough asphalt, 0.010 gravel, 0.0219 trail. The rider is taken to ride alone.

What a rider can hold: critical power read as a 30 minute effort, P = CP · (T / 30 min)^−0.10, range 0.07 to 0.15. How
much of the rider a ride uses is the sum of (P / S)^10 · t, so uneven riding costs more than its average.

**(b) Evidence strength.** Forces: validated on the road in one study. Shape of the power curve: Obs, large.
Exponent, drag areas and the steps of rolling resistance: assumptions.

**(c) Sources**

- Martin JC et al. 1998. Validation of a mathematical model for road cycling power. *J Appl Biomech* 14:276-291.
  doi:10.1123/jab.14.3.276, PMID 28121252. R² 0.97, standard error 2.7 W.
- Heil DP 2001. Body mass scaling of projected frontal area in competitive cyclists. *Eur J Appl Physiol* 85:358-366.
  doi:10.1007/s004210100424, PMID 11560092. Body frontal area ∝ mass^0.762.
- Maier T et al. 2018. Reliability of the virtual elevation method to evaluate rolling resistance of different mountain
  bike cross-country tyres. *J Sports Sci* 36:156-161. doi:10.1080/02640414.2017.1287935, PMID 28282753. Mean 0.0219.
- Debraux P et al. 2011. Aerodynamic drag in cycling: methods of assessment. *Sports Biomech* 10:197-218.
  doi:10.1080/14763141.2011.592209, PMID 21936289. **Drag areas per position UNVERIFIED** (table not read).
- McCole SD et al. 1990. Energy expenditure during bicycling. *J Appl Physiol* 68:748-753.
  doi:10.1152/jappl.1990.68.2.748, PMID 2318782. Riding behind others lowers oxygen uptake by 18 to 39 %; not used.
- Drake JP, Finke A, Ferguson RA 2024. Modelling human endurance: power laws vs critical power. *Eur J Appl Physiol*
  124:507-526. doi:10.1007/s00421-023-05274-5, PMID 37563307 (full text read in parts). 5805 cyclists. **The cyclists'
  exponents are not given in the parts read: 0.10 is an assumption.**
- virtual-cyclist (`glandais/virtual-cyclist`, MIT): how the forces, corners and braking are put together.

**(d) Use.** Finishing time, power per section, the power a climb time needs.

**(e) Must not claim** accuracy for a course without a comparison ride; a group, a bad road or traffic is not modelled.

**(f) Conflicts.** `StudioConstants.easyCeilingFractionOfCP` is untouched. The model has **not** been compared with real
rides yet: GoldenCheetah OpenData (G22) is the next step.

---

## 17. Running: pace on slopes and finishing time

**(a) Rule.** Pace ratio on gradient m (Kay 2012): 1 + 3.639m + 17.757m² − 3.100m³ − 23.834m⁴, straight beyond −26 % and
+32 %, clamped at 45 %. Downhill only half of the gain is credited until the runner's own hills are known. Personal model:
per 4 % class the median of the own ratio over the general one, weighted distance / (distance + 3 km), 0.7 to 1.5.
Walking is suggested from 20 %. Time: T2 = T1 (D2/D1)^k on the flat-equivalent distance; k = 1.06 (1.05 to 1.08) to the
half marathon, 1.10 (1.06 to 1.15) to the marathon, 1.15 (1.07 to 1.30) beyond; two races of clearly different length
give the runner's own k (1.03 to 1.20). Independent uncertainties add as squares.

**(b) Evidence strength.** Kay: fit to elite mountain race results. Riegel: record tables and one large survey (Obs).
Everything about the personal model, the halved downhill gain and k beyond the half marathon: assumptions.

**(c) Sources**

- Kay A 2012. Pace and critical gradient for hill runners: an analysis of race records. *J Quant Anal Sports* 8(4).
  doi:10.1515/1559-0410.1456 (Crossref). **Coefficients UNVERIFIED in the paper**; they are ai-running-coach's.
- Giovanelli N et al. 2016. Energetics of vertical kilometer foot races; is steeper cheaper? *J Appl Physiol*
  120:370-375. doi:10.1152/japplphysiol.00546.2015, PMID 26607247. Walking 8.5 % cheaper at 15.8° and steeper, not at 9.4°.
- Riegel PS 1981. Athletic records and human endurance. *Am Sci* 69:285-290. PMID 7235349 (no abstract).
- Vickers AJ, Vertosick EA 2016. An empirical study of race times in recreational endurance runners. *BMC Sports Sci Med
  Rehabil* 8:26. doi:10.1186/s13102-016-0052-y, PMID 27570626 (full text read in parts). k = 1.07 fits to the half
  marathon and is at least 10 minutes too fast for the marathon in half of the runners.
- World Athletics, athlete page of the 100 km record holder: marathon 2:25:33, 100 km 6:05:35 (k = 1.07; seen in a search
  result, not on the page). ai-running-coach uses 1.30.

**(d) Use.** Pace per section, finishing time, "if it were today" (`EnduranceRace.ifToday`: the same without the race
day's weather). `RaceDayForm` reads freshness from the existing forecast (topic 8) against the wearer's usual range. The two weeks
before the race are judged and not compared with; tired also takes more fatigue than fitness, fresh the opposite; with
fewer than one training day a week on record nothing is said (assumptions, 2026-12-23).

**(e) Must not claim** that training still to come will make the runner faster by a number, or that form predicts the
result.

**(f) Conflicts.** The recorded-run screen adjusts pace with Minetti's energy cost, the course model with Kay's pace: one
is a cost, the other a speed. `PlanSimulation.raceOutlook` still uses k = 1.06 for the marathon too, so its marathon time
is about 3 % quicker than the course model's from the same critical speed. Up to the half marathon they agree
(`EnduranceMirrorTests`). The screens must show one of them, best the course model's.

---

## 18. Weather and height

**(a) Rule.** Heat load = simplified WBGT: 0.567 T + 0.393 e + 3.94, e from the dew point. Between 7.5 and 15 nothing is
added. Per degree above: 0.6 % (0.3 to 1.2), used to heat 0.45 % (0.15 to 0.6); below: 0.3 % (0.1 to 0.5); under half an
hour in proportion. Wind on foot: 0.001 of the running cost per (m/s)² of air speed, a tail wind counts half. Height: 6.3 %
per 1000 m (4.6 to 7.5) above 300 m or above home. Heat classes 10, 18, 23, 28. The same loss is taken from cycling power
and from running speed.

Data: Open-Meteo, forecast up to 15 days ahead (16 with today), before that the median of ±3 days in five earlier
years; position rounded to 0.1°; "Weather: Open-Meteo" beside the data (CC BY 4.0). Usual wind has no direction and is
left out of the time. Sunrise and sunset by NOAA's formula.

**(b) Evidence strength.** Obs (1258 races; marathon results), small laboratory studies for wind and height. How it scales
for slower people, short races and cycling: assumptions.

**(c) Sources**

- Mantzios K et al. 2022. Effects of weather parameters on endurance running performance. *Med Sci Sports Exerc*
  54:153-161. doi:10.1249/mss.0000000000002769, PMID 34652333 (full text read in parts). Best at 7.5 to 15 °C WBGT; 0.4 ±
  0.4 % per degree above, 0.3 ± 0.2 % below; quotes 0.6 % for well-trained runners; medical classes.
- Ely MR et al. 2007. Impact of weather on marathon-running performance. *Med Sci Sports Exerc* 39:487-493.
  doi:10.1249/mss.0b013e31802d3aba, PMID 17473775. Slower runners lose more.
- Tatterson AJ et al. 2000. Effects of heat stress on physiological responses and exercise performance in elite cyclists.
  *J Sci Med Sport* 3:186-193. doi:10.1016/s1440-2440(00)80080-8, PMID 11104310. Power −6.5 % at 32 against 23 °C, 60 %
  humidity, 30 minutes, 11 riders; the rule gives about 5.8 %.
- Racinais S et al. 2015. Consensus recommendations on training and competing in the heat. *Sports Med* 45:925-938.
  doi:10.1007/s40279-015-0343-6, PMID 26002286. One to two weeks of heat training.
- Davies CT 1980. Effects of wind assistance and resistance on the forward motion of a runner. *J Appl Physiol*
  48:702-709. doi:10.1152/jappl.1980.48.4.702, PMID 7380693. Pugh LG 1971. The influence of wind resistance in running and
  walking. *J Physiol* 213:255-276. doi:10.1113/jphysiol.1971.sp009381, PMID 5574828. Pugh's strong-wind numbers would give
  about twice the coefficient used.
- Wehrlin JP, Hallén J 2006. Linear decrease in VO2max and performance with increasing altitude. *Eur J Appl Physiol*
  96:404-412. doi:10.1007/s00421-005-0081-9, PMID 16311764. Eight athletes, 300 to 2800 m.
- Simplified WBGT: listed as "ACSM 1987" in a comparison of approximations (PMC9941479) and in open code as the Australian
  Bureau of Meteorology's; the bureau's own page could not be opened (**attribution UNVERIFIED**).
- NOAA Global Monitoring Division. General Solar Position Calculations (read). Open-Meteo API documentation (read).

**(e) Must not claim** a safe race in the heat. In the extreme class the page warns before it shows a time.

**(f) Conflicts.** The approximation assumes full sun and light wind and reads too high at night and under cloud.

---

## 19. Pacing, aid stations, time limits, night

**(a) Rule.** Even effort. Running: pace follows the slope model; from four hours the pace drifts from 5 % faster to 5 %
slower than average. Cycling: base power on the flat, +8 % uphill (never above critical power in a long ride), +4 % into
wind above 3 m/s, 40 % on descents over 3 %; the base is set so that the whole ride uses the rider exactly once. Three
strategies: all out 100 %, steady 96 % power or 98 % speed, safe 90 % or 94 %. All out is not offered with a known
condition, pulse medication, under 18, pregnancy or in the year after a birth; pregnancy leaves safe only; open warning
signs leave no plan. Night on trail +5 %, on descents up to +13 %. A time limit is "tight" with under 30 minutes in hand or
when a slow day misses it.

**(b) Evidence strength.** Direction: laboratory and modelling studies. Every size: assumption.

**(c) Sources**

- Abbiss CR, Laursen PB 2008. Describing and understanding pacing strategies during athletic competition. *Sports Med*
  38:239-252. doi:10.2165/00007256-200838030-00004, PMID 18278984.
- Swain DP 1997. A model for optimizing cycling performance by varying power on hills and in wind. *Med Sci Sports Exerc*
  29:1104-1108. doi:10.1097/00005768-199708000-00017, PMID 9268969.
- Drake 2024 (topic 16). Renfree A et al. 2016. The influence of performance level, age and gender on pacing strategy
  during a 100-km ultramarathon. *Eur J Sport Sci* 16:409-415. doi:10.1080/17461391.2015.1041061, PMID 26034882.
- ai-running-coach (MIT): night and time-limit rules, its own assumptions.

**(e) Must not claim** that a limit will be met.

---

## 20. Eating and drinking in a race

**(a) Rule**

| Time | Carbohydrate an hour |
|---|---|
| to 75 min | none (from 45 min a sweet sip) |
| to 2.5 h | 30 to 60 g |
| longer | 45 to 60 g; practised stomach up to its own amount, never above 90 g |
| over 6 h on foot | 30 to 50 g unless practised |

Drink 400 to 800 ml an hour by heat and body size, with a sweat test 50 to 80 % of the loss, never more than is lost, at
most 800 ml (750 over six hours), always "when thirsty". Sodium only over two hours or for heavy sweaters: half to all of
what the drink replaces, at most 1 g an hour. Loading over 90 minutes: 8 to 10 g per kg a day, one day, two from three
hours. Last meal 1 to 2.5 g per kg three hours before, 5 to 10 ml per kg to drink. Caffeine only for people used to it:
3 mg per kg an hour before, at most 200 mg at once and 400 mg in all (200 mg in the year after a birth). Per-kg amounts
use at most the weight at a body-mass index of 25, or 90 kg. Known condition: no loading, breakfast, sodium or caffeine
numbers, "ask your doctor". Pregnancy: no loading, sodium or caffeine numbers. Under 18: no loading, no caffeine.

**(b) Evidence strength.** Position statements on RCTs for carbohydrate, fluid and caffeine. Sodium in the race: weak. The
weight cap, the heat steps and the cautious loading: assumptions.

**(c) Sources**

- Thomas DT, Erdman KA, Burke LM 2016. Nutrition and athletic performance. *Med Sci Sports Exerc* 48:543-568.
  doi:10.1249/mss.0000000000000852, PMID 26891166 (numbers read in the Dietitians of Canada edition). 30 to 60 g/h, up to
  90 g/h; 10 to 12 g/kg for 36 to 48 h; 1 to 4 g/kg 1 to 4 h before; 5 to 10 ml/kg; 0.4 to 0.8 l/h; sodium over 2 h,
  above 1.2 l/h or for salty sweat.
- Jeukendrup A 2014. *Sports Med* 44 Suppl 1:S25-33. doi:10.1007/s40279-014-0148-z, PMID 24791914.
- Bussau VA et al. 2002. Carbohydrate loading in human muscle: an improved 1 day protocol. *Eur J Appl Physiol* 87:290-295.
  doi:10.1007/s00421-002-0621-5, PMID 12111292. 10 g/kg filled the stores in one day (n = 8).
- Tiller NB et al. 2019. *J Int Soc Sports Nutr* 16:50. doi:10.1186/s12970-019-0312-9, PMID 31699159.
- Sawka MN et al. 2007. *Med Sci Sports Exerc* 39:377-390. doi:10.1249/mss.0b013e31802ca597, PMID 17277604.
- Baker LB et al. 2016. *J Sports Sci* 34:358-368. doi:10.1080/02640414.2015.1055291, PMID 26070030. 35.9 ± 10.4 mmol/l.
- Hew-Butler T et al. 2017. Exercise-associated hyponatremia: 2017 update. *Front Med* 4:21.
  doi:10.3389/fmed.2017.00021, PMID 28316971. Drinking beyond thirst is the main cause.
- Hoffman MD, Stuempfle KJ, Valentino T 2015. *Sports Med Open* 1:39. doi:10.1186/s40798-015-0040-x, PMID 26709371. Sodium
  does not prevent cramps, nausea or hyponatremia in a 161 km race.
- Guest NS et al. 2021. *J Int Soc Sports Nutr* 18:1. doi:10.1186/s12970-020-00383-4, PMID 33388079.
- EFSA 2015. Scientific opinion on the safety of caffeine. *EFSA Journal* 13(5):4102. doi:10.2903/j.efsa.2015.4102 (read as
  a search summary of the abstract; the page itself refused access).

**(e) Must not claim** that sodium prevents cramps, that drinking more helps, or an amount for someone who is ill.

---

## 21. Race week, race day, afterwards, shoes

**(a) Rule.** The week holds what surrounds the training: rules, kit, forecast, familiar food, loading, bag, two good
nights; the planner keeps the sessions (taper, topic 4). Morning: last meal three hours before, caffeine 60 minutes
before, warm-up 25 minutes for races under an hour, 15 under two, none beyond. Splits: even effort, or a second half 1 %
faster. After: a marathon gives 7 days without hard running (2 rest, 5 easy) and 7 to return; shorter 3 to 8 days in
all; over six hours 3 + 7 + 14; cycling about half. Shoes: worn in after 30 km, worth a look at 500 km, worn at 800 km;
race shoes 250 and 400 km.

**(b) Evidence strength.** Obs for the marathon markers, one laboratory study for shoes; the rest is practice (Expert) or
assumption.

**(c) Sources**

- Bosquet 2007 (topic 4), Bernat-Adell 2021 (topic 10), Thomas 2016 and Guest 2021 (topic 20).
- Cook SD, Kester MA, Brunet ME 1985. Shock absorption characteristics of running shoes. *Am J Sports Med* 13:248-253.
  doi:10.1177/036354658501300406, PMID 4025676. About 70 % left after 500 miles on runners' feet.
- Kong PW et al. 2009. Running in new and worn shoes: a comparison of three types of cushioning footwear. *Br J Sports Med* 43:745-749. doi:10.1136/bjsm.2008.047761, PMID
  18801775.

**(e) Must not claim** that replacing shoes prevents injuries.

---

## 22. Several sports on one pair of legs (engine 4)

Added 2026-12-22 with planning engine 4. This topic separates what a study supports from what NOOP assumed to make
one rule out of it.

**(a) Rules in the engine**

| Rule | Basis |
|---|---|
| One figure per session for what it asks of the legs: endurance minutes × effort (easy 1, moderate 1.5, threshold 2, hard 2.5) × the sport's share (running 1, hiking 0.8, cycling 0.6, rowing 0.5, walking 0.4, swimming 0.1); a hard leg set counts 4 | **Assumption.** That running costs the legs more than cycling at the same effort is described (Millet 2009: eccentric work and impact); the shares are not from a study |
| A week's leg figure stays under 1.2 × the most of the four weeks before, never under 300 | **Assumption**, the weekly ceiling of topic 3 read on this figure |
| A week of one sport stays under 1.2 × the most of the four weeks before; running also under 1.3 × over two weeks | 1.3 over two weeks: Nielsen 2014 (topic 3), novice runners only. The other sports have no such study and keep the ceiling alone |
| The whole week's load (minutes × effort, all sports) stays under 1.2 × | **Assumption** (existing rule) |
| At most three hard sessions a week with up to five training days, four with more; heavy leg days count | **Assumption.** At most two hard endurance sessions stands as before (Q37) |
| The day after hard endurance holds no heavy leg work and no second hard session | Direction: Stanley 2013, Thomas 2018 (topic 10, 24 to 48 h). One whole day is NOOP's reading |
| Heavy leg days are never next to each other | Thomas 2018 (fatigue up to 48 to 72 h), read as at least one day between |
| One day a week stays without a session unless the wearer's own fixed sessions fill it | **Assumption** (habit) |
| A race on the way ranked B: endurance shortened by 41 % for half the shorter end of its full taper (4, 5 or 7 days), then 3, 5 or 7 easy days | 41 %: Bosquet 2007 for a full taper (topic 4). Half the length and the easy days are an **assumption**; no study was found on tapers for races on the way |
| Ranked C: trained through, only the two days before and the day after stay easy | **Assumption** (coaching practice) |
| The taper's length follows how long the race takes, in any sport | Bosquet 2007 pooled swimming, cycling and running; the cut points at 80 and 150 minutes are an **assumption** that keeps the former running table (10 km, half marathon, marathon) |

**(b) Sources added**

- Millet GP, Vleck VE, Bentley DJ 2009. Physiological differences between cycling and running: lessons from
  triathletes. *Sports Med* 39:179-206. doi:10.2165/00007256-200939030-00002, PMID 19290675. Title and record checked
  in PubMed on 2026-12-22; the statement above rests on general knowledge of the review, its text was not read again.

---

## 23. Kinds of rides and runs in the session library (engine 4)

The library holds 198 rides (`StudioRideTable`): 179 interval structures from Domestique (Apache-2.0) and 19 of NOOP's
own. A structure was taken only when it kept the limits of its kind; `StudioSessionLibraryTests` checks every line.
Shares are of critical power. The records below were checked in PubMed on 2026-12-22 and their abstracts read; the full
texts were not. The groups were small and mostly trained cyclists or runners, so the studies support the *kind* of
session. The dose limits in the table are NOOP's reading of the sessions they used.

| Kind | Work, one block, whole ride | About this kind | Limits |
|---|---|---|---|
| Steady (tempo) | 76 to 87 %, 1 to 90 min, 20 to 90 min | common practice | assumption |
| Sweet spot | 88 to 94 %, 4 to 30 min, 20 to 90 min | common practice, no trial found | assumption |
| Threshold | 95 to 102 %, 4 to 30 min, 16 to 60 min | topic 7 (threshold work 90 to 100 % of critical speed); Seiler 2013 (recreational cyclists: 4 × 8 min gained more than 4 × 16 and 4 × 4 min) | assumption |
| Threshold with surges | 80 to 110 %, up to 5 min, 15 to 60 min | common practice, no trial found | assumption |
| Long intervals | 106 to 120 %, 2 to 5 min, 10 to 30 min | Seiler 2013; Stepto 1999 (8 × 4 min just under peak power improved the 40 km time trial) | assumption, range from topic 7 |
| Short intervals | 105 to 130 %, 15 to 60 s, 6 to 20 min | Rønnestad 2015 and 2020 (3 × 13 × 30/15 s improved more than effort-matched 5 min blocks, 7 to 9 riders a group) | assumption |
| Hard repeats | 121 to 170 %, 20 to 120 s, 3 to 12 min | Stepto 1999 (12 × 30 s far above peak power improved the time trial, 12 × 60 s at peak power did not) | assumption |
| Sprints | all out, 6 to 20 s, up to 6 min | Gist 2014 (sprint intervals, mostly 30 s) | assumption |
| Heavy gear | 76 to 94 %, 3 to 10 min at 55 to 70 per minute | Kristoffersen 2014: twelve weeks at 40 per minute and moderate effort improved nothing, the same time at a free rate did. Paton 2009: hard sprints with jumps probably helped more at 60 to 70 than at 110 to 120 per minute. **Offered to swap in, never planned** | assumption |
| Long with a strong finish | up to 105 %, after 50 easy minutes at least | Maunder 2021 describes the loss of power late in a ride. That training for it helps is an **assumption** | assumption |
| Fast legs | easy, 1 to 2 min fast turns | common practice | assumption |

Runs (`StudioRuns`), fast minutes in one run as a share of the week's running:

| Kind | Share, minutes | About this kind |
|---|---|---|
| Threshold | 10 %, 12 to 40, blocks up to 12 min (one block up to 20) | topic 7. The tenth of the week is a coaching rule taken over from the open project vtrain, not a finding |
| Intervals | 8 %, 9 to 24, 3 min | topic 7 |
| Hills | 5 %, 6 to 12, 1 min | Barnes 2013 (every one of five uphill programmes improved the 5 km, no clear best); assumption for the dose |
| Fartlek | 10 %, 8 to 24 | common practice |
| Gets faster | 12 %, 10 to 30 | common practice |
| Treadmill | the same run at 1 % incline | Jones & Doust 1996 (nine trained men; at their two slowest speeds, up to 12 km/h, a flat belt was no different) |

**Sources**

- Rønnestad BR et al. 2015. *Scand J Med Sci Sports* 25:143-51. doi:10.1111/sms.12165, PMID 24382021.
- Rønnestad BR et al. 2020. *Scand J Med Sci Sports* 30:849-857. doi:10.1111/sms.13627, PMID 31977120.
- Seiler S et al. 2013. *Scand J Med Sci Sports* 23:74-83. doi:10.1111/j.1600-0838.2011.01351.x, PMID 21812820.
- Stepto NK et al. 1999. *Med Sci Sports Exerc* 31:736-41. PMID 10331896.
- Gist NH et al. 2014. *Sports Med* 44:269-79. doi:10.1007/s40279-013-0115-0, PMID 24129784.
- Paton CD et al. 2009. *J Strength Cond Res* 23:1758-63. doi:10.1519/JSC.0b013e3181b3f1d3, PMID 19675486.
- Kristoffersen M et al. 2014. *Front Physiol* 5:34. doi:10.3389/fphys.2014.00034, PMID 24550843.
- Maunder E et al. 2021. *Sports Med* 51:1619-1628. doi:10.1007/s40279-021-01459-0, PMID 33886100.
- Barnes KR et al. 2013. *Int J Sports Physiol Perform* 8:639-47. PMID 23538293.
- Jones AM, Doust JH 1996. *J Sports Sci* 14:321-7. PMID 8887211.

---

## Strap inputs for this engine (WHOOP 4.0 vs 5.0 / MG)

Public facts only (manufacturer and press descriptions, plus this repository's own protocol documentation). GPS
never comes from the strap; it comes from the phone.

| Input | WHOOP 4.0 | WHOOP 5.0 | WHOOP MG | What it feeds in the engine |
|---|---|---|---|---|
| Heart rate (optical) | yes | yes | yes | TRIMP lane, HR zones, WHO minutes, HR recovery, HR at equal pace or cadence |
| R-R intervals / HRV | yes (R-R in sensor records, `docs/PROTOCOL_SENSORS.md` type 47) | yes (packet 40) | yes | Readiness and morning advice; never a performance promise (§9.2 rule 7) |
| Skin temperature | yes | yes (manufacturer says improved sensor) | yes | Illness signal, cycle context (Q70); not used by the planner directly |
| SpO2 | yes per public specs; NOOP's 4.0 records carry raw red/IR scalars that are not a percentage (`docs/PROTOCOL_SENSORS.md:133`) | yes | yes | Not used by the planner |
| Accelerometer / gyroscope | yes; motion data too sparse to stage sleep or detect in-bed reliably (AGENTS.md, #345) | yes (IMU records, about 100 samples per record) | yes | Steps and cadence for walks without GPS (5.0 / MG); 4.0 cadence: unknown for this use |
| Steps | unknown in NOOP for 4.0 | stored about once a second (§8.1) | same | Walking minutes, cadence-HR marker (Lab) |
| ECG | no | no | yes (single-lead, medical feature) | Not used by the planner |
| Blood pressure | no | no | manufacturer feature with cuff calibration; not decoded for this engine | Not used |
| GPS | no | no | no | Phone: pace, distance, CS, anchor, splits |

So: every load, zone and WHO rule works on all three straps; walking cadence markers need 5.0 / MG; critical
speed, pace zones and race predictions need phone GPS (or a footpod) on any strap; HRV-based morning advice
works on all three. Unknown: whether 4.0 data allow reliable per-minute cadence.

---

## Engine constants (copy table)

All values are defaults; "NOOP" in the source column means a NOOP choice informed by, but not stated in, the
evidence, and must be labelled so in code comments.

| Name | Value | Range | Role | Source |
|---|---|---|---|---|
| `concurrentMinGapHours` | 3 | 3 to 6 | hard for every same-day pair (engine 4; NOOP widened it from power and advanced) | Schumann 2022; Petré 2021 |
| `concurrentPreferredGapHours` | 6 | 6 to 24 | soft | Robineau 2016 |
| `strengthFirstWhenStrengthRanksHigher` | true | | soft | Murlasits 2018; Eddens 2018 |
| `heavyLegsBeforeKeyRunHours` | 48 | 48 to 72 | hard (exists, `HybridWeek.clearDays`) | Thomas 2018; Q73 |
| `heavyLegsToFailureClearHours` | 72 | | soft | Morán-Navarro 2017; Thomas 2018 |
| `hardRunBeforeHeavyLegsHours` | 24 | | soft | NOOP (inference from topic 1 and 10) |
| `easyShareFloor.leisure` | 0.80 | 0.70 to 0.80 | soft (decided 0.80, Q37) | Seiler 2010; Rosenblat 2025 |
| `easyShareFloor.under3h` | 0.70 | 0.65 to 0.80 | soft, needs owner decision | Festa 2019; Rosenblat 2025 (NOOP extrapolation) |
| `easyCeilingFractionOfCS` | 0.80 | 0.78 to 0.84 | soft | Hunter 2024 (82.3 %, CI 81.1 to 83.6) |
| `maxHardEnduranceSessions` | 1 (≤3 days), 2 (≥4 days) | | hard (exists) | Q37 |
| `maxHardSessions` | 3 (≤5 days), 4 (≥6 days), heavy leg days included | | hard (engine 4) | NOOP (topic 22) |
| `twoWeekRunCeiling` | 1.30 | | hard for runs (engine 4) | Nielsen 2014 |
| `singleSessionCap` | 1.10 × longest of 30 days | | hard (exists) | Frandsen 2025 |
| `weeklyGrowth` / `weeklyCeiling` | 1.10 / 1.20 | | soft, habit (exists) | Buist 2008 (null); Nielsen 2014 (30 % over 2 weeks) |
| `lighterEveryWeeks` | 3 beginners, 4 others | 3 to 5 | soft (exists) | practice (Expert) |
| `taperVolumeCut` | 0.41 to 0.60 | | hard with race date | Bosquet 2007; Wang 2023 |
| `taperDays` | 7 to 10 (races under 80 min), 10 to 14 (under 150), 14 to 21 (longer, running), about 7 (strength) | | soft | Bosquet 2007; Smyth 2021; Travis 2020 |
| `taperKeepsIntensity` | true | | hard | Bosquet 2007 |
| `maintain.endurance` | 2 sessions/week at usual intensity, or 13 to 26 min sessions | | hard floor for "keep" goals | Hickson 1981, 1982, 1985; Spiering 2021 |
| `maintain.strength.under60` | 1 session/week, 1 set per exercise, same load | | hard floor for "keep" goals | Spiering 2021; Bickel 2011 |
| `maintain.strength.60plus` | 2 sessions/week, 2 to 3 sets | | hard floor | Spiering 2021; Bickel 2011 |
| `hardSetRIRMax` | 4 (weight 1 − RIR/5) | | counting (exists) | Robinson 2024; NOOP |
| `indirectSetWeight` | 0.5 | | counting (exists) | Pelland 2026 |
| `hypertrophySetsPerMuscleWeek` | 6–10 / 10–16 / 12–20 by tier | ≥ 10 from intermediate | soft (exists) | Schoenfeld 2017; Baz-Valle 2022; ACSM 2026 |
| `strengthSetsPerPatternWeek` | 4 to 10 | | soft (new) | Ralston 2017; Pelland 2026; Androulakis-Korakakis 2020 |
| `strengthFrequencyPerPattern` | 2 to 3 per week | | soft | Grgic 2018; Currier 2023; Pelland 2026 |
| `strengthLoadFloor` | 0.80 × e1RM for main work | | soft | Currier 2023; ACSM 2026 |
| `hypertrophyRepRange` | 6 to 15 (to 30 isolation) | | soft | Lopez 2021; Schoenfeld 2021 |
| `targetRIR.strength` / `.hypertrophy` | 1 to 3 / 0 to 3 | | soft | Robinson 2024; Refalo 2023 |
| `rirReportError` | ±1 rep | | display / autoreg tolerance | Halperin 2022 |
| `autoregLoadStep` | −5 % or +2.5 to 5 % when RIR off by ≥ 2 | | offer only | NOOP |
| `deloadSetShare` | 0.55 (on need) | 0.50 to 0.60 | exists | Q20; Bell 2023 (Expert) |
| `e1rmRepCeiling.anchor` | 10 | 10 to 12 | proposed (display keeps 12) | Reynolds 2006 |
| `cs.minEfforts` | 3 | ≥ 3 | hard for a CS value | Smyth 2020; Muniz-Pumares 2019 |
| `cs.effortDurationMinutes` | 2 to 15 | | hard | Jones & Vanhatalo 2017; Muniz-Pumares 2019 |
| `cs.windowWeeks` | 6 to 8 | | soft | Hunter 2023 |
| `cs.useDPrimeFromHabitualData` | false | | hard | Hunter 2023; Galbraith 2014 |
| `wbal.tau` | 546·e^(−0.01·(CP − P)) + 316 s | | Lab display only | Skiba 2012 (via secondary source) |
| `banister.tauFitnessDays` / `tauFatigueDays` | 42 / 7 (EWMA description only) | fitted values 17 to 59 / 6 to 32 | display only, never fitted per person | Hellard 2006; `TrainingLoadEngine` |
| `banister.fitPerPerson` | false (Lab only with ≥ 1 test/week for ≥ 12 weeks) | | hard | Hellard 2006; Vermeire 2022; NOOP threshold |
| `recovery.easyHours` | 0 to 24 | | none | Stanley 2013 |
| `recovery.thresholdHours` | 24 to 48 | | soft floor 24 | Stanley 2013 |
| `recovery.intervalHours` | ≥ 48 | | hard floor 48 between hard endurance | Stanley 2013; Wiewelhove 2015 |
| `recovery.raceEasyDays` | 7 | | soft | Bernat-Adell 2021 (NOOP rounding) |
| `who.moderateMinutes` / `vigorousMinutes` | 150 to 300 / 75 to 150, strength ≥ 2 days | | hard floor for health goal | Bull 2020 |
| `strengthForHealthMinutes` | 30 to 60 per week | | soft | Momma 2022 |
| `busyWeek` | 2 × 30 min full body + 75 min vigorous or 150 min moderate | | template | Iversen 2021; Bull 2020 |
| `choiceOptions` | 2 to 4 | | UI rule | Patall 2008 |
| `planStabilityWeeks` | 8 | 8 to 12 | soft | Lally 2010 |
| `cyclePhasePlanning` | false | | hard | McNulty 2020; Colenso-Semple 2023; §9.5 |
| `testEveryWeeks` | 6 to 8 | | offer | Q34, Q78; Hunter 2023 |
| `reportableChange.oneRM` | ≥ 6 to 8 % | | display | Grgic 2020 (CV 4.2 %); Hopkins 2000; NOOP |
| `RunTime` exponent | 1.06 / 1.10 / 1.15 (half / marathon / beyond) | 1.05 to 1.08 / 1.06 to 1.15 / 1.07 to 1.30 | display | Riegel 1981; Vickers 2016; NOOP beyond the half |
| `GradientPace.downhillShare` | 0.5 of Kay's gain | | display | NOOP |
| `RidePower.loss` | 0.10 | 0.07 to 0.15 | display | shape Drake 2024; value NOOP |
| `WeatherEffect.hot` / `cold` | 0.6 % / 0.3 % per degree of heat load outside 7.5 to 15 | 0.3 to 1.2 % / 0.1 to 0.5 % | display | Mantzios 2022; Ely 2007; upper end NOOP |
| `WeatherEffect.altitude` | 6.3 % per 1000 m above 300 m | 4.6 to 7.5 % | display | Wehrlin & Hallén 2006 |
| `RaceFuel.carbsCeiling` | 90 g an hour | | hard | Thomas 2016 |
| `RaceFuel.drinkCeiling` | 800 ml an hour (750 over 6 h), never above the sweat loss | | hard | Thomas 2016; Tiller 2019; Hew-Butler 2017 |
| `RaceFuel.caffeineDose` / `caffeineDay` | 200 mg / 400 mg | | hard | EFSA 2015 |

---

## Three findings most likely to change the design

1. **The "personal athlete model" cannot be a fitted Banister model.** Individual fits need frequent maximal
   tests, their parameters are ill-conditioned (Hellard 2006: fatigue time constant 6 to 32 days for one
   athlete) and the parameters drift with load. The pre-start simulation should therefore simulate constraints
   and planned load against the wearer's usual, not personal performance outcomes. Personal estimates should be
   the few that are measurable from ordinary data: critical speed from best GPS segments (not D′), e1RM per lift,
   usual weekly load and adherence.
2. **Volume and frequency targets have to depend on the goal, not only on experience.** Strength shows sharply
   diminishing returns to volume but benefits from frequency; hypertrophy keeps responding to volume up to about
   20 sets with frequency a free choice (Pelland 2026, ACSM 2026). Concurrent interference is small and matters
   mainly for power goals and trained lifters with same-session endurance (Schumann 2022, Petré 2021), so the
   hard rules belong to hours of separation and order, not to forbidding mixed weeks.
3. **The 80 % easy floor and the two-week fixed taper are stricter or narrower than the evidence for the people
   the Studio serves.** Recreational athletes do as well or better on pyramidal or more threshold-heavy
   distributions at low volume (Rosenblat 2025, Festa 2019), and marathon tapers of up to three weeks are
   associated with better results (Smyth 2021, Wang 2023). Both are owner decisions (Q37), so the Studio needs
   these as goal- and volume-dependent parameters rather than constants.

---

# Measured sessions (training overhaul, stage 3, 2026-12-22)

Topics 30 to 32 belong to the measured values of sessions: `Packages/StrandTraining/.../Measure`. They stand at the end
of the file, numbered from 30, because three other branches wrote topics 15 to 21 at the same time. Here every number
is marked **belegt** (a source says it) or **Annahme** (NOOP chose it). Abstracts were read on PubMed on 2026-12-22;
full texts were not.

## 30. Learning a threshold from ordinary sessions

Code: `ThresholdLearning`, `ThresholdOffers`. A learned value is only ever an offer; it reaches the plan after the
wearer's yes (G3).

**Critical power from a power meter.** Work = CP · t + W′, least squares over the best efforts of 3 to 15 minutes.

| Number | Value | Mark | Source |
|---|---|---|---|
| Model | W = CP · t + W′ | belegt | topic 7 (Jones 2010; Karsten 2015) |
| Effort length | 2 to 15 min; read at 3, 4, 5, 6, 8, 10, 12, 15 min | belegt / steps Annahme | topic 7 |
| Efforts needed | 3 | belegt | topic 7 |
| Window | 8 weeks | belegt (6 to 8) | Hunter 2023, topic 7 |
| Range shown | at least ±5 % | belegt (SEE 4.5 to 5.8 % in the field) | Karsten 2015, topic 7 |
| Hard = last minute reached 90 % of maximal heart rate | 0.90 | Annahme | as `AthleteModel` for runs |
| No quarter below 85 % of the effort's mean | 0.85 | Annahme | |
| A shorter effort within 1 % of a longer one is left out | 0.01 | Annahme | |
| Longest effort ≥ 2.5 × the shortest, R² ≥ 0.99, SE ≤ 5 % | | Annahme | |
| W′ believed between 4 and 50 kJ, never shown or used | | Annahme | topic 7 on W′ from habitual data |

**Swim threshold from pool lengths.** Distance = CSS · t + D′. From a 200 and a 400 m swim this is exactly
200 / (t400 − t200), the formula the stated test already uses; the test compares the two.

| Number | Value | Mark | Source |
|---|---|---|---|
| Model, linear over 50 to 400 m (r² > 0.997) | D = a + b · T | belegt | Wakayoshi 1992 |
| Two distances, 200 and 400 m, are enough | | belegt | Dekerle 2002 |
| Range shown | at least ±3.2 % | belegt (how far this speed lay above a 30-minute swim) | Dekerle 2002 |
| D′ is no measure of anaerobic capacity | not used | belegt | Dekerle 2002 |
| Break that ends an effort | over 3 s | Annahme | |
| D′ believed between 3 and 60 m | | Annahme | |
| Always "at least" | | Annahme | heart rate in water does not show whether a swim was all-out |

**Hour power from climbs, no power meter.** Lift + rolling + still-air drag, divided by the drivetrain's efficiency.

| Number | Value | Mark | Source |
|---|---|---|---|
| Force model | R² 0.97, SE 2.7 W against a power meter | belegt | Martin 1998 |
| Accuracy of the climb estimate | bias −0.95 %, 95 % limits −10.4 to +8.5 %; range shown ±10 % | belegt | Millet 2014 |
| Gradients | 4.4 to 10.7 % studied; 4.4 to 12 % used | belegt / upper end Annahme | Millet 2014 |
| Drivetrain efficiency | 0.976 | UNVERIFIED (not in the abstract) | attributed to Martin 1998 |
| Rolling resistance 0.004, drag area 0.35 m², bicycle and clothes 10 kg | | Annahme | |
| Air density | 1.225 kg/m³ at sea level, standard atmosphere | belegt | ISO 2533 |
| 20 minutes hold 95 % | 0.95 | belegt on average, up to about 40 W off for one person | Borszcz 2018 |
| Other lengths by a power law through that point | (t / 60 min)^0.047 | Annahme | |
| Two climbing days needed; each quarter rises ≥ 2 % | | Annahme | |

The result is tested against a second published rule that knows neither rolling nor air: W/kg = VAM / (200 + 10 · grade
in %) (Ferrari, 53x12.com 2003, seen only as cited by Wikipedia). The two agree within 10 % between 6 and 10 %.

Hour power and critical power are not the same number: McGrath 2021 measured 266 W and 282 W on the same riders. The
offer says how it was found.

**When it is offered.** A difference above the method's own error (5 / 10 / 3.2 %, belegt as above). A lower value, or
one the wearer declined, only after 8 weeks (Annahme). A climb estimate never questions a measured value (Annahme).

## 31. What one session says

Code: `SessionInsights`, `RouteComparison`.

| Number | Value | Mark | Source |
|---|---|---|---|
| Decoupling | (EF1 − EF2) / EF1, halves of the session | belegt as practice (Friel) | as `AthleteModel` |
| Only from 40 min, mean heart rate ≤ 85 % of maximum, pace varying ≤ 10 % (power ≤ 15 %) | | Annahme | as `AthleteModel`; the power limit is new |
| Pace is compared only up to 10 m climbing per km | | Annahme | |
| Long-run drift | heart rate / speed per 5 km against km 5 to 10 | belegt | Smyth 2022 |
| Onset above 1.025; low < 1.1, moderate, high ≥ 1.2 at km 35 to 40 | | belegt | Smyth 2022 |
| Shown from 20 km, classes only for a run that reached 40 km | | Annahme | the classes were made on marathons |
| Durability | best 5 min after ≥ 20 kJ/kg against the best before 10 kJ/kg | belegt steps | Mateo-March 2025: no loss up to 10 kJ/kg, a loss above |
| Vertical ratio | rise / step length | definition | |
| Form is averaged from 140 steps a minute | | Annahme | |
| First against last quarter only at the same pace (±5 %) | | Annahme | |
| Same route | 90 % of 100 points within 40 m, same direction, length ±8 % | Annahme | |
| Change per heartbeat only from three earlier attempts | | Annahme | |

No norm table for running form and no sentence that a value prevents injuries (R12).

## 32. The radar of a race

Code: `RaceRadar`. An axis is what the wearer showed divided by what the race asks for. No comparison with others. Too
little data gives a reason instead of a value.

| Number | Value | Mark | Source |
|---|---|---|---|
| Share of threshold in the race | 100 % up to 30 min | belegt (a threshold lasts about 20 to 30 min) | Jones 2019 |
| | 93.0 % at 2 h 30, 78.9 % at 6 h | belegt for runners | Smyth & Muniz-Pumares 2020 |
| | the same curve for cycling and swimming; 55 % at 24 h; straight lines between | Annahme | |
| Reserve above threshold | 15 kJ, 150 m running, 15 m swimming | Annahme | |
| Climbing counted as distance | 1 m up = 8 m flat | belegt for fell runners | Scarf 2007 |
| Uphill 55 %, downhill 30 % of a mountain race | | Annahme | |
| Longest session | 80 % of a ride (≤ 6 h), 75 % of a run (≤ 3 h), 60 % of a trail race (≤ 7 h), 80 % of a swim | Annahme | coaching practice |
| Weekly time | 1.2 × the race, with a floor and a cap per sport | Annahme | |
| Durability needed | 95 %, on trails 90 %; only from 90 min | Annahme | |
| 50 m sprint needed | 1.2 × threshold speed | Annahme | |
| Climbing rate | best 10 min on ≥ 8 % slopes, two outings | Annahme | |
| Change since four weeks ago | above 3 % (speed), 5 % (power), 10 % (estimates, volume) | belegt where topic 30 says so, else Annahme | |
| Focus | gap × min(1, weeks left / 4, 6 or 8) | Annahme | |

**Sources of topics 30 to 32**

- Martin JC et al. 1998. *J Appl Biomech* 14:276-291. doi:10.1123/jab.14.3.276, PMID 28121252.
- Millet GP et al. 2014. *Int J Sports Physiol Perform* 9:777-782. doi:10.1123/ijspp.2013-0320, PMID 24306321.
- Wakayoshi K et al. 1992. *Eur J Appl Physiol* 64:153-157. doi:10.1007/BF00717953.
- Wakayoshi K et al. 1992. *Ann Physiol Anthropol* 11:301-307. doi:10.2114/ahs1983.11.301.
- Dekerle J et al. 2002. *Int J Sports Med* 23:93-98. doi:10.1055/s-2002-20125.
- Borszcz FK et al. 2018 (topic 14). McGrath E et al. 2021. *Int J Exerc Sci* 14:45-59. doi:10.70252/ISYH9512.
- Mateo-March M et al. 2025. *J Sci Med Sport* 28:661-665. doi:10.1016/j.jsams.2025.02.009, PMID 40148210.
- Maunder E et al. 2021. *Sports Med* 51:1619-1628. doi:10.1007/s40279-021-01459-0 (durability as a concept).
- Smyth B et al. 2022. *Sports Med* 52:2283-2295. doi:10.1007/s40279-022-01680-5.
- Smyth B, Muniz-Pumares D 2020. *Med Sci Sports Exerc* 52:2637-2645. doi:10.1249/MSS.0000000000002412.
- Jones AM et al. 2019. *Physiol Rep* 7:e14098. doi:10.14814/phy2.14098.
- Scarf P 2007. *J Sports Sci* 25:719-726. doi:10.1080/02640410600874906, PMID 17454539.

---

Topics 40 to 44 belong to triathlon, duathlon and open water swimming (stage 4 of the training overhaul). Marks as in
topics 30 to 32: **belegt** (a source says it) or **Annahme** (NOOP chose it). The sources were opened on 2026-12-22; the
list at the end says for each whether the abstract or the full text was read.

## 40. Dividing the week of a triathlon or duathlon

Code: `StudioMultisport`, `MultisportWeek`.

| Number | Value | Mark | Source |
|---|---|---|---|
| Hours of recreational athletes before an Olympic distance | 6 to 9 a week; 28 % swimming, 44 % riding, 28 % running | belegt, nine athletes | Falk Neto 2021 |
| Hours before a full distance | 12.9 a week on average, 20.9 in the biggest week | belegt, 15 amateurs | Esteve-Lanao 2017 |
| Shares, sprint and Olympic | swim 20, ride 45, run 35 % | Annahme | near Falk Neto 2021, less swimming and more running because running explained most of the result there (about 47 %, ride 36, swim 18: Figueiredo 2016) |
| Shares, half and full distance | swim 15, ride 55, run 30 % | Annahme | ride and run explained about 40 % each at the full distance (Figueiredo 2016) |
| Shares, duathlon | half and half | Annahme | no study found |
| Weak side | its share × 1.35, then all brought back to 100 % | Annahme | |
| Biggest week | 5 h sprint, 7 h Olympic, 10 h half, 13 h full, never more than the wearer offers | Annahme, inside the ranges above | |
| Longest swim, ride, run (minutes) | sprint 45/75/45, Olympic 60/120/75, half 70/180/105, full 90/300/150 | Annahme | |
| Mostly easy | 68 % of the time was easy; more easy time went with faster races at the full distance | belegt, nine athletes | Muñoz 2014 |
| Taper | 7 to 10 days sprint and Olympic, 10 to 14 half, 14 to 21 full | Annahme around two weeks | Bosquet 2007 (topic 4), Banister 1999, Clemente-Suárez 2019 (two weeks) |

Growth keeps the limits of topics 3 and 22; one leg load counts all sports. A session grows by at most 8 % a week
(**Annahme**, a little under the general tenth). A sport near its target waits, so the weak side catches up, and a day
with two sessions holds two sports.

## 41. The run after the ride

Code: `MultisportWeek.withBrick`, `MultisportContent.brickRun`, `MultisportRace.runLoss`.

| Number | Value | Mark | Source |
|---|---|---|---|
| Extra energy cost of running after a ride | 1.6 to 11.6 %, least in the best athletes | belegt | Millet & Vleck 2000 |
| Oxygen uptake after 40 km of riding | 51.7 against 48.3 ml/kg/min, heart rate 175 against 168 | belegt, seven men | Hue 1998 |
| How long running feels uneven | about 680 m after a 40 km ride | belegt | Weich 2022 |
| Shorter steps after the ride | about 0.1 m | belegt | Olcina 2019 |
| Run slower than the same distance alone, sprint and Olympic | 5 % (2 to 12 %) | Annahme, read from the first two rows | |
| The same, half and full distance | 8 % (3 to 15 %), 12 % (5 to 25 %) | Annahme | no study found |
| First run of a duathlon held back | 3 % (1 to 6 %) | Annahme | |
| Run off the bike every week, first 10 min, later 15, 20, 30 or 40 min by format | | Annahme | short runs practise the uneven part; no study of the best length found |

## 42. How hard each part of the race is

Code: `MultisportRace.rideShare` (on screen "Race effort on the bike"), `swimShare`.

| Number | Value | Mark | Source |
|---|---|---|---|
| Ride in a sprint | 179.7 of 216.3 W, about 83 % | belegt, 15 men | Andrade 2023 |
| Ride in an Olympic distance | 165.3 of 216.3 W, about 76 % | belegt, same men | Andrade 2023 |
| Ride at the full distance | 188 of 274 W, about 69 % of the power at the ventilatory threshold | belegt, eleven athletes | Laursen 2002 |
| Planned ride | 85, 80, 75, 68 % of threshold power | Annahme next to these; the half distance has no study found | |
| Never more than the rider can hold for the time the ride takes | | model | topic 17 |
| Swimming a sprint at 80 to 85 % of the time-trial speed made the ride and the whole race faster than 98 to 102 %; at 90 to 95 % only the ride was faster | | belegt, nine men | Peeling 2005 |
| Swim in races | 106 % (sprint) and 102 % (Olympic) of critical speed | belegt | Andrade 2023 |
| Planned swim | 98, 97, 95, 92 % of threshold speed | Annahme, on the calm side | Fujito 2025: best 10 km swimmers held 92.7 % |

## 43. Open water

Code: `StudioSwim.openWater`, `StudioStepText.tip`.

| Number | Value | Mark | Source |
|---|---|---|---|
| Looking up every six to nine strokes | | Annahme (coaching practice) | no study found |
| Blocks of 7 or 10 min, one easy minute between | | Annahme | |
| The long swim moves outdoors with the build | | Annahme | |
| The long swim is one steady swim without a break, for a beginner its second half | | Annahme | |
| Extra distance swum | up to 5 % | Annahme | |
| One point of technique per drill | | coaching practice | |
| Threshold speed | from the wearer's own pool sessions | topic 30 | |

## 44. Race day over three parts

Code: `MultisportRace.plan`.

| Number | Value | Mark | Source |
|---|---|---|---|
| Carbohydrate eaten in races | 62 to 71 g an hour (full distance), 65 g (half) | belegt | Pfeiffer 2012 |
| Serious stomach trouble | about 31 % at the full distance, 14 % at the half | belegt | Pfeiffer 2012 |
| More carbohydrate on the ride made the run 4 % faster | 1.8 g a minute | belegt, ten athletes | McGawley 2012 |
| Amounts an hour | as `RaceFuel` | topic 20 | |
| Nothing in the water, the upper amount on the ride, the lower on the run | | Annahme | |
| Both changes together | 4, 5, 8, 15 min | Annahme | |
| Width of a change the wearer names | −20 to +25 % | Annahme | |
| Wetsuit in open water | 3 % faster, 0 to 5 % | belegt for the middle: 1500 m 3.2 %, 400 m 5.0 % faster in 14 swimmers | Cordain 1991, Quagliarotti 2021 (size uncertain) |
| Pace a wearer names for half an hour in the water | ±5 % | Annahme | |
| Weather | the hour each run falls into, nothing for swim and ride | topic 18 for the run, the rest Annahme | |
| At the start | 90 min before, place set up 80 min before | Annahme | |
| Both changes practised | once, 4 days before | Annahme | |
| Days after the race | the longer of the running alone and the whole length as a ride | Annahme on topic 21 | |
| Target time of a triathlon for the radar | shared by the planner's round paces | Annahme | |
| Ride time | −2.5 to +5 % for wind and corners | Annahme | |
| Range of the finishing time | the parts' ranges added as squares | Annahme that they miss independently | |

**Sources of topics 40 to 44** (abstract read, unless it says full text)

- Andrade VFDS et al. 2023. *Eur J Sport Sci* 23:885-895. doi:10.1080/17461391.2022.2072772, PMID 35502595.
- Banister EW et al. 1999. *Eur J Appl Physiol* 79:182-191. PMID 10029340.
- Clemente-Suárez VJ, Ramos-Campo DJ 2019. *Int J Environ Res Public Health* 16:2807. PMID 31390818.
- Cordain L, Kopriva R 1991. *Br J Sports Med* 25:31-33. doi:10.1136/bjsm.25.1.31, PMID 1913028.
- Esteve-Lanao J et al. 2017. *Front Physiol* 8:298. doi:10.3389/fphys.2017.00298. Full text, PMC5447032.
- Falk Neto JH et al. 2021. *Sports* 9:94. doi:10.3390/sports9070094. Full text, PMC8309729.
- Figueiredo P et al. 2016. *J Strength Cond Res* 30:2406-2415. PMID 26808853.
- Fujito Y et al. 2025. *J Funct Morphol Kinesiol* 10:302. PMC12371947.
- Hue O et al. 1998. *Eur J Appl Physiol* 77:98-105. doi:10.1007/s004210050306, PMID 9459528.
- Laursen PB et al. 2002. *Eur J Appl Physiol* 87:433-440. doi:10.1007/s00421-002-0659-4, PMID 12172884.
- McGawley K et al. 2012. *Appl Physiol Nutr Metab* 37:664-671. PMID 22616665.
- Millet GP, Vleck VE 2000. *Br J Sports Med* 34:384-390. doi:10.1136/bjsm.34.5.384, PMID 11049151.
- Muñoz I et al. 2014. *Int J Sports Physiol Perform* 9:332-339. PMID 23921084.
- Olcina G et al. 2019. *Sports* 7:115. PMID 31100906.
- Peeling PD et al. 2005. *Br J Sports Med* 39:960-964. doi:10.1136/bjsm.2005.020370, PMID 16306507.
- Pfeiffer B et al. 2012. *Med Sci Sports Exerc* 44:344-351. doi:10.1249/MSS.0b013e31822dc809, PMID 21775906.
- Quagliarotti C et al. 2021. *Int J Sports Physiol Perform* 16:1217-1224. doi:10.1123/ijspp.2020-0808, PMID 34311439.
- Weich C et al. 2022. *Front Sports Act Living* 4:1065741. PMID 36589784.
