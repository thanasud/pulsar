<p align="center"><img src="StrandiOS/Resources/Assets.xcassets/AppIcon.appiconset/icon_1024.png" alt="Pulsar" width="112"></p>

<h1 align="center">Pulsar</h1>

Pulsar reads a WHOOP strap you own over Bluetooth and works out recovery, effort, sleep and training on your iPhone.
There is no account and no server.

It is a personal, non-commercial fork of [NOOP Forge](https://github.com/DX23876/noop_forge) 13.1.1 by DX23876, which builds on
[NOOP](https://github.com/ryanbr/noop) by ryanbr and its contributors. Nearly everything here is their work.
See [ATTRIBUTION.md](ATTRIBUTION.md).

<<<<<<< HEAD
## What is different from NOOP Forge

- A much smaller app: pictures are built for one phone, and the debug symbol table is removed.
- The coach sees every night from the strap: bedtime, wake time, naps, and when each sleep stage happened.
- The coach answers in the language you write in.
- An exported log shows whether the widgets can read the app's data.

## Install with SideStore

Add this source, then install Pulsar from it:

```text
https://raw.githubusercontent.com/thanasud/pulsar/main/altstore-source.json
```

When SideStore asks about app extensions, keep them. The widgets need them.
=======
<p align="center">
  <a href="https://github.com/DX23876/noop_forge/releases/latest"><img alt="Release 13.1" src="https://img.shields.io/badge/release-13.1-C8902F?style=for-the-badge"></a>
  <img alt="iPhone, iPad, Mac, Apple Watch and Android" src="https://img.shields.io/badge/iPhone%20%C2%B7%20iPad%20%C2%B7%20Mac%20%C2%B7%20Watch%20%C2%B7%20Android-234F9E?style=for-the-badge">
  <a href="LICENSE"><img alt="License: PolyForm Noncommercial 1.0.0" src="https://img.shields.io/badge/license-PolyForm%20NC-6B737B?style=for-the-badge"></a>
  <a href="https://ko-fi.com/dx23876"><img alt="Support NOOP Forge on Ko-fi" src="https://img.shields.io/badge/Ko--fi-support%20Forge-FF7FA8?style=for-the-badge&logo=kofi&logoColor=white"></a>
  <a href="https://discord.com/invite/wKgyqVdjrP"><img alt="Discord: Noop Community" src="https://img.shields.io/badge/Discord-Noop%20Community-5865F2?style=for-the-badge&logo=discord&logoColor=white"></a>
</p>

<p align="center">
  <img src="docs/assets/screenshots/v13.0.0/hero.webp" width="940" alt="Four screens of NOOP Forge in demo mode: Today with the Charge, Effort and Rest rings over a mountain photograph, the Health tab with last night's vitals, Today in dark mode and the muscle map">
</p>
<p align="center"><sub>NOOP Forge 13.0 in demo mode, with made up numbers. Since 13.1 the app looks calmer: only the score rings glow.</sub></p>

> [!WARNING]
> **Keep your strap away from the official WHOOP app.** It installs firmware updates by itself. On WHOOP
> 5.0 and MG, firmware **50.43.1.0** and **50.43.2.0** are reported to hold back data from independent
> apps, and WHOOP offers no way back. Never connect the strap to the WHOOP app again and uninstall it.
> [What has been reported and how to check your strap](https://dx23876.github.io/forge/firmware/).

> [!NOTE]
> **A locked WHOOP 5.0 or MG strap can be patched through [straplab.org](https://straplab.org).** Strap Lab is an
> independent project, not part of NOOP Forge. Many people, among them members of the NOOP Discord, report that history
> syncs again afterwards. NOOP Forge has not tested it on a strap of its own and cannot undo a flash. Flashing can brick the
> strap, void the warranty and break WHOOP's terms, so read Strap Lab's own warning first.

> [!TIP]
> **Forge is free. A WHOOP membership costs $199 to $359 a year.** Forge is built by one person in spare time:
> 3,026 changes on 124 different days since July 2026 and 17 releases, for iPhone, Mac, Apple Watch and Android.
> If it saves you a membership, the price of one month on [Ko-fi](https://ko-fi.com/dx23876) keeps it moving.
> [Why it helps](https://dx23876.github.io/forge/support/)

## What it is

NOOP Forge reads your WHOOP strap over Bluetooth and works everything out on your own device: how well
you recovered, how hard your day was, how you slept and how your training is going. Your data never has
to leave your phone and there is nothing to subscribe to.

More than 500 features, checked against the code. The main areas:

| Area | What you get |
|---|---|
| **Today** | Living Charge, Effort and Rest rings, a board of 26 measure and about 20 card tiles you arrange yourself, a timeline of the day, one Log sheet for everything |
| **Scores** | Every factor with your own range and its effect, a scoring guide, history pages, the whole history rescored once when a formula changes |
| **Sleep** | Stages against your typical night, sleep debt, a bedtime for full recovery, editing and adding nights, a silent strap alarm per weekday that can follow your phone's alarm, a wind-down reminder, a sleep history with hours, efficiency, resting heart rate and HRV |
| **Health** | Vitals in your own range, six focus areas, about 55 metrics in Explore, a per-second Deep Timeline, a 60-second HRV reading, Trends, Compare, a weekly report |
| **Stress and mind** | Hourly stress, stress check-ins with a buzz, 22 breathing patterns, resonance pace, a journal where every habit exists once with amount and time, what went together with your days, What works, mood, caffeine, water, cycle awareness |
| **Training** | A Training tab for doing, with strength, walking and running plans in one week; strength logger with last time's sets and progression hints, rest timer on the Lock Screen, supersets, plate calculator, 1,324 exercises named the way gyms in your country name them, routines and a plan builder that knows your goal; past workouts imported from FIT, GPX and TCX |
| **Running and cycling** | GPS with honest distance, voice feedback, zone and pace warnings, auto-pause, interval plans, pacer, elevation, GPX and FIT export |
| **Muscles and load** | A muscle map for balance, fatigue and strength, strength and cardio load kept apart, room today, daily advice, VO₂max |
| **Goals** | Daily to long-term goals with fair pace, protection for bad weeks, badges and records, widgets, Watch and Siri |
| **Body, energy, nutrition** | Weight trend and forecast, tape and body fat, progress photos, three estimates of what you burn, a food log with barcode and label reading, a nutrition score, a diet plan with twelve ways of eating |
| **ECG** | 30-second readings on the WHOOP MG, on iPhone and on Android, with analysis, marked beats and an Apple Watch comparison |
| **AI coach** | Optional, your own key, server or ChatGPT plan, 40 data tools, morning and evening briefings, plan book, a memory you can see and delete, ten data permissions |
| **Everywhere** | Home and Lock Screen widgets, Live Activities, Siri, an Apple Watch app, a Mac app with a menu bar showing your rings, Android with Health Connect |
| **Your data** | Imports from WHOOP, Apple Health, Health Connect, Hevy, Strong, FitNotes, Liftosaur, Oura, Fitbit, Garmin, Mi Fitness and workout files; one backup file, saved daily to a folder you choose; a switch for each kind of data written to Apple Health and Health Connect |

Every area explained, with pictures: [dx23876.github.io/forge/features](https://dx23876.github.io/forge/features/).
The full reference: [Feature guide](docs/FEATURES.md).

## Why Forge

There are four free apps for a WHOOP strap: [ryanbr/noop](https://github.com/ryanbr/noop), Aura,
OpenStrap Edge and NOOP Forge. Forge is the one to pick if you want:

- **every Apple device and Android on one core**, so each device shows the same numbers;
- **the deepest training tools**, from the gym notebook to the muscle map;
- **every number explained**, with formula changes applied to your whole history in one controlled step;
- **the complete source in the open**, and releases built by GitHub from it with a SHA-256 checksum and a signed provenance record for every file;
- **NOOP carried forward**: every change of the original project is merged, and Forge keeps building while the original has been quiet since 26 October 2026.

The others are ahead in places, and the comparison says where:
[four apps side by side](https://dx23876.github.io/forge/compare/).

## Install

| Device | How |
|---|---|
| **iPhone and iPad** (iOS 17+) | Add `https://raw.githubusercontent.com/DX23876/noop_forge/main/altstore-source.json` in [AltStore](https://altstore.io) or [SideStore](https://sidestore.io), then install NOOP Forge |
| **Mac** (macOS 13+) | Download the zip from the [latest release](https://github.com/DX23876/noop_forge/releases/latest), move NOOP to Applications, right click and Open |
| **Apple Watch** | The `full` IPA from the release page, signed with the [Forge Signer](https://dx23876.github.io/forge/sign/) |
| **Android** (8+) | The APK from the [latest release](https://github.com/DX23876/noop_forge/releases/latest) |

Step by step, Feather and Apple Health, checking a download and moving from another app:
[install guide](https://dx23876.github.io/forge/install/). Backups from ryanbr/noop open in Forge.

## Privacy

Everything stays on your device. There is no NOOP server and no account, and nobody, the developer
included, can see your data. The app goes online only for a short daily update check (on by default, can
be switched off) and for what you turn on or press yourself: the AI coach, Hevy sync, food lookups,
weather for races and outdoor training, exercise media, and votes, wishes or problem reports on the project page. No ads, no tracking, no
analytics.
Details: [Privacy and security](docs/PRIVACY_SECURITY.md).

## For the technically curious

| Topic | Read |
|---|---|
| How every score is calculated, with sources | [Analytics](docs/ANALYTICS.md) · [FAQ](docs/FAQ.md) |
| Every feature in detail | [Feature guide](docs/FEATURES.md) |
| One core, several platforms | [Cross-platform](docs/CROSS_PLATFORM.md) · [Android](docs/ANDROID.md) · [Android status](docs/fork/android/STATUS.md) |
| The AI coach | [Coach guide](docs/fork/COACH.md) |
| How the app talks to the strap | [Protocol](docs/PROTOCOL.md) |
| Code, building, contributing | [Architecture](docs/ARCHITECTURE.md) · [Build](docs/BUILD.md) · [Fork guide](docs/FORK_GUIDE.md) · [Contributing](docs/CONTRIBUTING.md) |
| Everything else | [Documentation map](docs/README.md) |

<details>
<summary><b>How the code is built</b></summary>

All logic lives in Swift packages that run without the app, without a strap and without Bluetooth. The
apps for iPhone, Mac and Watch are thin layers on top, and so is Android: its Kotlin code handles
Bluetooth, Android services and the screens and asks the same Swift core for every number.

```
 Apps        iPhone · iPad · Mac · widgets · Apple Watch     Android (Kotlin, Compose)
 Coach       chat, AI providers, tools, goals, permissions
 ─────────────────────────────────────────────────────────────
 Bridge      NoopCoreJNI           the shared core for Android
 Core        StrandCore            daily analysis, rebuilds, backups, energy, food, sync
 Design      StrandDesign          colours, components, charts (Apple only)
 Training    StrandTraining        routines, exercises, set maths
             MuscleMap             muscles and body maps
 Memory      SemanticMemory        on-device search for the coach
 Import      StrandImport          WHOOP, Apple Health, Strong, Hevy, Oura, Garmin…
 Analytics   StrandAnalytics       HRV, recovery, strain, sleep, load
 Storage     WhoopStore            SQLite database and migrations
 Protocol    WhoopProtocol         reading the strap's Bluetooth data
             OuraProtocol · PolarProtocol
```

The app never sends commands that could change or erase anything on the strap, and checks every message
from it for transmission errors. Patching the strap's firmware is a separate step on [straplab.org](https://straplab.org),
outside this project.

</details>

## Taking part

- **Ideas and votes:** [Discussions](https://github.com/DX23876/noop_forge/discussions/categories/ideas), one
  idea per thread; press the upvote arrow on the ones you want.
- **Bugs:** an [issue](https://github.com/DX23876/noop_forge/issues/new/choose) with a strap log.
- **Questions and setup help:** the [Noop Community Discord](https://discord.com/invite/wKgyqVdjrP), the
  shared NOOP community, so say which app you run.
- **Code:** welcome, but open an idea or an issue first and wait for a yes. The scope rules are in
  [CONTRIBUTING](docs/CONTRIBUTING.md).

## About the project

NOOP Forge is an independent, non-commercial fork of [ryanbr/noop](https://github.com/ryanbr/noop) and
not the official NOOP app. The original project deserves the credit for the strap connection, the scores
and the design. NOOP Forge is not affiliated with WHOOP.

The Bluetooth work builds on community research, with thanks to
[`johnmiddleton12/my-whoop`](https://github.com/johnmiddleton12/my-whoop) (WHOOP 4.0),
[`b-nnett/goose`](https://github.com/b-nnett/goose) (WHOOP 5.0/MG),
[OpenStrap](https://github.com/OpenStrap) (MG ECG) and
[`groue/GRDB.swift`](https://github.com/groue/GRDB.swift) (database).
>>>>>>> v13.2.0-dx

> [!IMPORTANT]
> The pictures are built for the **iPhone 16 Pro on iOS 26 or later** only. On any other device, use
> [NOOP Forge](https://github.com/DX23876/noop_forge) instead.

> [!WARNING]
> Keep the strap away from the official WHOOP app. It updates the strap's firmware by itself, and some versions are reported to
> hold data back from independent apps.

## License

[PolyForm Noncommercial 1.0.0](LICENSE). Keep the required notices in [NOTICE](NOTICE) in every copy. Please also read
[DISCLAIMER.md](DISCLAIMER.md) and [TERMS.md](TERMS.md). Pulsar is not affiliated with, endorsed by or sponsored by WHOOP, Inc.,
and it is not a medical device.
