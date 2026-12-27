# Forge rounds after the app-wide review (2026-12-17)

Source: the app-wide UX review and the navigation map of 2026-12-17 (private pages of the owner).
The owner accepted every recommendation on 2026-12-17. This file is the work list; it is done
when every item is built on iOS and Android, translated, and checked on screenshots.

## Decisions

1. In German sentences only the score names the wearer chose appear (no mixed "Charge"/"Erholung").
2. Goals get one line on Today; they stay under You as well.
3. Every proactive notification goes through the conversation ledger, so the "How much should Forge say?" dial governs all of them.
4. "Export everything" as readable files and "Delete everything on this phone" with confirmation.
5. One inbox for coach letters and app messages, reachable from the bell on Today and from search.
6. The coach thumb becomes effective: "not helpful" goes to the ledger and shows as "less of this" on "What Forge learned".
7. Deleting shows one shared undo bar everywhere; a confirmation only for a whole meal or several workouts.
8. Health shows stress, weight, body and breathing as tiles on its start page, no area pages.
9. Energy and water live on the Nutrition tab.
10. You keeps only "me": profile, goals, journal, learned, data. Tool tiles move to their tabs.
11. The same header on every tab: search, plus, gear; the bell only on Today.
12. The Health Monitor page goes; its parts move (live HR, sync, fitness age), the widget opens Health.
13. Everything unvalidated lives in the Lab, with a quiet "from the Lab" note where it acts. Live sessions stay where they are for now.
14. Page pictures via ChatGPT later, after structure and design of a page are settled.

## Packages (wave 1, one agent each, disjoint files)

- A Today and scores: origin of every Today figure, one effort target, one strap clock, calibration line, VoiceOver band word, hit targets, goals line, basis line under the day advice, illness hint with signals and "doesn't fit", pause state, last known state at launch.
- B Logging and deleting: shared undo bar, food/meal/weight/workout/journal/intake deletes, cart guard, visible save failures.
- C One voice: all notifiers through the ledger, no morning duplicates, interruption levels, the 1-10 question on the notification and the watch, widget timestamps and deep links, shortcut names.
- D Coach and learning: receipts with undo for coach entries, effective thumb, "doesn't fit" on letters, corrections read by plans/activity/patterns, learned page with counts, dial shows the pause, send hints in chat.
- E Your data: readable full export, delete everything, backup before restore, restore during setup, setup warning, first-hours progress.
- F Navigation: Health Monitor removal, duplicates merged, "All in <tab>" footers, same header, You only "me", inbox via search, tab and page survive a restart, Lab rule.
- G Language: wrong translations, one word per term, no method names on screens, error template, number formats.
- H Sleep, health detail, access: partial nights and source in Forge sleep, "usual" with its count, pre-sleep heart rate and night heart-rate dip, one day boundary, contrast of the third text colour, verdicts kept at large text.

## Wave 2 (after wave 1 is merged and checked)

Strength coaching in the gym (labelled heuristic), jet-lag plan, Control Center controls, fasting timer,
year letter, announcement of newly learned things, launch-speed measurement, "How accurate is Forge?" page,
heart-rate recovery in the history, patterns for everyone after the real-data count.

Analysis migration required: no (presentation, routing, notifications, export; no derived value changes meaning).
