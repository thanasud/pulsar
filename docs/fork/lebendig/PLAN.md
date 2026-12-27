# Forge as one counterpart: build plan

Owner's go 2026-12-17 on every recommendation of the concept page "Forge als Gegenüber" (decisions.md, same day).
One branch, `feature/lebendig`. Inventories beside this file: `speakers.md` (every voice), `android-map.md`.

Rules for every step: logic in the core or in the shared Swift files Android compiles through `NoopCoreJNI`
(`Packages/NoopCoreJNI/Sources/NoopCore/Shared/` links them); Kotlin only for UI. New core API through
`SwiftCore.nativeCall(op, json)` (`CoreCall+*.swift`, `CoreX.swift`, `core/CoreX.kt`, JSON-shape tests both sides).
Analysis migration required: no for every step below unless a step says otherwise.

## Step 1 (P0b, done first because everything asks it): the conversation ledger

- `WhoopStore`: v125 `conversationEntry` + `conversationPreference` (`ConversationStore.swift`), oracle entry.
- `StrandCore/Conversation/ConversationLedger.swift`: the eight rules (said keeps its place, urgent passes, dial and
  pause, voice off or rarer, topic fatigue 3 → 7 days → 21 days, one voice per owned moment, one fact one carrier,
  day budget 5/2/0 for nice-to-know in the moment). `Book` = ask (records), peek, seen, answered, acted, put away,
  preferences.
- Core ops for Android: `conversation.ask`, `conversation.mark`, `conversation.preferences`, `conversation.setPreference`,
  `conversation.recent`.

## Step 2 (P0a): a calm morning, one question, answers with a reader

1. Morning letters never open as a cover (`AppMessageInbox.popupLetter` skips `.morningLetter`); the morning talk card
   carries "Read <coach>'s letter" when today's letter exists. Weekly review, suggestion and result letters still pop.
2. The journal morning sheet no longer opens on its own by default (`journal.morning.enabled` default false, the
   setting stays). Instead the morning talk, once answered, offers "Add to yesterday" when yesterday's page has open
   rows (`JournalBook.morningDue`). New `MomentumDestination.journalYesterday`, handled on both phones.
3. The morning talk and the workout moment go through the ledger (`morningTalk.<day>`, `workoutMoment.<start>`), and
   their answers are marked answered; a put-away card is marked put away.
4. Receipts instead of "Noted":
   - morning: "Noted. N more nights, then I compare how you felt with the measured night." Once enough answers exist
     (`FeltSleep.minimum` per side), the comparison itself: how long the nights you called poor were against the ones
     you called rested (description only, never a cause).
   - workout: the felt answer stands on the session (workout detail) and in the coach's self reports; the session
     RPE reminder does not ask again for a session already answered.
5. Morning pushes: the coach check-in, the brief scheduler, morning advice and the morning letter notification ask the
   ledger (`moment: morning, channel: push`); the first one in the morning wins, an app already opened this morning
   (the morning talk card was shown) silences the rest.
6. A state line under the rings, one resolver (`TodayStateLine` in the core): night still arriving / night complete and
   when synced / strap silent since / carried Charge. Replaces `dayAnswer`'s carried-only caption on iOS and its twin
   on Android.

## Step 3 (P1): what the app learned, and how much it may say

- Page "How much should Forge say?" (dial quiet/important/companion, pause 7 days, every voice with its last saying
  and its switch). From Settings and from every "Why am I seeing this?".
- Page "What Forge learned about you": plan adaptations (`CoachRecommendationAdaptation`, sports paused, preferred
  times), activity-detection answers, confirmed patterns, coach memory facts, felt-sleep comparison. Each with
  "Not true" / "Forget" (writes `conversationPreference learned.<id>`; the adaptation honours it).
- Receipts: after a sleep edit or a weight entry, the before/after of what moved, with undo.
- Journal answer progress line ("14 days with magnesium, about 6 more until I can compare").

## Step 4 (P1): life events

- Sick: while the status holds, a rest card replaces the advice; each morning "Back on your feet?" (Yes / Not yet);
  Yes ends the status and starts the comeback week (`TrainingComeback`).
- Back after a gap (two or more days without data or without opening): one calm card with what arrived.
- Strap back: "Caught up: N nights saved."
- First real Charge: one larger moment, once, with what it was measured against.
- After an analysis update: one line on what moved for the wearer.

## Step 5 (P2, after the count on the owner's real data): discoveries for everyone

Count first (pull the iPhone DB): confirmed hidden patterns per year, trivial ones, forecast hit rate. Then open
patterns/suggestions/experiments to all, one experiment model, act-with-undo buttons, evening hand-over buttons.

## Step 6: Android pass, tests, photo round

Android twins of every screen change; `Tools/check_platform_parity.py`, package tests, Tools tests, i18n gate;
one photo round iOS and Android side by side; the owner rates the German sentences.

## Progress (2026-12-17)

- Step 1 done: `2a7f119dc` (ledger, v125, core ops).
- Step 2 done: `4c56b495b` (letter carried by the morning talk, journal sheet off by default with "Add to yesterday",
  felt-sleep comparison in "Noted", morning advice and letter pushes ask the ledger on both phones, check-in push stands
  down while the morning letter is on).
- Open, needs the owner: after a workout two questions remain, the card's "How did it feel?" (easy/right/hard, read
  only by the card) and the session rating 1 to 10 (feeds Training Load). Folding them means either writing the coarse
  feel into the rating (changes Effort pricing, an analysis change) or the card asking the 1 to 10 itself. Left as is.
- Journal progress line already exists (`JournalSheets` "N more days with it until it is clear"); nothing to build.
- Receipts after a sleep edit or weight entry: deferred; the rescore after an edit runs later, so a before/after
  needs a hook after `requiresLocalRescore` finishes.
- Steps 3 and 4 in progress (voice dial page, learned page, today state line and life events).
