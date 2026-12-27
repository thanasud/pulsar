# Demo data and capture starts

How a debug build is started on one page, filled or empty, for simulator and emulator photo rounds. Every option
here exists in DEBUG builds only (iOS `#if DEBUG`, Android `BuildConfig.DEBUG`); a release build ignores them.
The page registry `docs/fork/pages.json` lists every start route with its page; `Tools/parity_shots.sh` and
`Tools/screens` read it; `Tools/test_screen_registry.py` holds it to the route tables in the code.

## Starting a build

iOS (simulator, launch arguments; the bundle id follows `BUNDLE_ID_PREFIX`, `com.noopapp.noopai` by default):

```bash
xcrun simctl launch <udid> <bundle id> --demo-data --demo-route jetlag
xcrun simctl launch <udid> <bundle id> --demo-fresh --demo-tab today
```

Android (emulator, Intent extras; demo flavour `io.github.dx23876.noop.demo.debug`, full flavour
`io.github.dx23876.noop.debug`):

```bash
adb shell am start -n io.github.dx23876.noop.demo.debug/com.noop.ui.MainActivity --es demo_route jetlag
adb shell am start -n io.github.dx23876.noop.debug/com.noop.ui.MainActivity --ez demo_fresh true --es demo_tab today
```

## Start options

| iOS argument | Android | What it does |
|---|---|---|
| `--demo-data` | the demo flavour itself | Skips terms, onboarding and What's New and seeds the shared demo account (`DemoDataset`, `FoodDemoSeed`, `JournalDemoSeed`, `DemoExtrasSeed`) into an empty store. |
| `--demo-seed` | none | The older Apple-only seeder (`AppleDemoSeeder`); also skips the gates. |
| `--demo-fresh` | `--ez demo_fresh true` | Skips terms, onboarding and What's New and seeds nothing, so every page shows its empty state. |
| `--demo-tab <tab>` | `--es demo_tab <tab>` | Opens a tab: `today`, `health` (also `trends`), `training`, `sleep`, `nutrition`, `coach`. |
| `--demo-route <name>` | `--es demo_route <name>` | Opens one page over the tabs; the names are in `pages.json`. |
| `--demo-screen <name>` | none | Renders one harness view without the shell (`DemoScreens` in `StrandiOSApp.swift`). |

`--demo-fresh` writes no data, but it does not clear any: a store seeded by an earlier `--demo-data` start keeps
its account. For empty states, start from a fresh install (`xcrun simctl uninstall`, `adb shell pm clear`). On
Android the reliable empty start is the full flavour with `demo_fresh`: the demo flavour seeds whenever something
opens the core; a background job may do that before the activity reads the extra.

## Routes added for the Forge pages (2026-12-18)

| Route | iOS | Android |
|---|---|---|
| `jetlag` | `ForgeRoute.jetLag` (`ForgeJetLagView`) on Today's stack | `ForgeJetLagOverlay` |
| `learned` | "What Forge learned" (`LearnedAboutYouView`) on the You sheet | `ForgeSettingsSub.Learned` |
| `accuracy` | "How accurate is Forge?" (`AccuracyView`) on the You sheet | `ForgeSettingsSub.Accuracy` |
| `yearletter` | The year letter in `CoachLetterView`, built as Trends' "Your year" builds it | `CoachLetterDialog` after `openYearLetter` |

## What the demo account holds

Both phones seed the same account through the shared core, so a page can be held against its twin. Besides the
200 days of scores, nights, workouts, lifts, runs, meals, weight, cycle log and four months of journal answers,
`DemoExtrasSeed` (StrandCore) adds the pages the account alone left empty:

- a trip planned five days ahead, six hours west of home (east when home is already far west): the jet-lag page
  shows its plan, Today shows no card yet;
- five ended overnight fasts of twelve hours, the newest ending three days ago, so the fasting card keeps its idle
  picture;
- the pulse around the end of the runs between 22 and 120 days ago, so heart-rate recovery has sessions, the
  recent ones recovering a little faster; nothing in the last 21 days, which the daily pass scores;
- how a dozen sessions felt (not the last two days, so Today still asks) and four detected stretches answered as
  everyday movement or housework, so "What Forge learned" has lines beside the felt-sleep line the journal gives;
- the year so far as an unread letter in the inbox, posted by each app after the seed (the inbox is per platform).

The extras run once per store (cursor `demo.extras.v1`) and only on a store that holds the demo's mornings, so a
demo store seeded before 2026-12-18 gets them on its next start. The iPhone posts the year letter whenever the
inbox holds none; Android posts it only with a fresh seed (otherwise Trends' "Your year" builds it).
