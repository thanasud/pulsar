# Attribution

NOOP is an independent, unofficial, local-first app for macOS, Android and iOS. It is not affiliated
with, endorsed by, or connected to WHOOP, Inc. "WHOOP" is used nominatively only to
identify the hardware the app interoperates with.

NOOP builds on prior community reverse-engineering and interoperability work:

## WHOOP 4.0 protocol + Swift packages
- **`johnmiddleton12/my-whoop`** — the `WhoopProtocol` and `WhoopStore` Swift packages
  (vendored under `Packages/`), the WHOOP 4.0 BLE framing/command/decode work, and the
  iOS collection logic that NOOP's `WhoopBLE`/`Collect` layers are adapted from.
  See `DISCLAIMER.md` (carried over from that project).

## WHOOP 5.0 / MG protocol
- **`b-nnett/goose`** — the WHOOP 5.0 BLE reverse-engineering (service UUID family
  `fd4b0001-…`, CRC16-Modbus header, CLIENT_HELLO, and the "puffin" packet types)
  that NOOP's `DeviceFamily` Whoop-5 path and `whoop5_protocol.json` are ported from.
- **OpenStrap** (`OpenStrap/edge`, `OpenStrap/protocol`, MIT, Copyright (c) 2026 OpenStrap)
  — the WHOOP MG ECG reading flow (the R17 reading state machine, the result-plus-heart-rate
  category table and the capture lifecycle), ported to Swift in `Whoop5EcgReading.swift` and
  `EcgReadingController.swift` from release v0.10.0, when OpenStrap was MIT-licensed (it moved to
  AGPL-3.0 on 2026-10-10; nothing from later releases is ported). The full MIT licence text for those
  ports ships with the app as `Strand/Resources/ThirdParty/OpenStrap-LICENSE.txt` and opens from
  Settings › Acknowledgements.

## Xiaomi Smart Band (Mi Band) import
- **`artyomxx/xiaomi-band-ios-export`** — documented the Mi Fitness iOS app's on-device
  SQLite layout (`DataBase/<user_id>/de/<user_id>.db`, JSON `value` columns, the `*_day`
  rollups and the `sleep` table's `items[]` hypnogram with state codes). NOOP's
  `XiaomiBandImporter` is **re-derived** from those findings and verified against a real
  Mi Band 10 export; **no code is copied** (the reference tool is AGPL, NOOP is not).
- **Gadgetbridge** (`Freeyourgadget/Gadgetbridge`) — referenced only for *protocol facts*
  about the live Mi-protobuf BLE stack in the roadmap's research notes. GPLv3; NOOP copies
  **none** of its code and has not built the live lane.

## Facts learned from a decompiled app

The facts-only doctrine above is usually applied to other open-source RE projects. It applies the same
way when a fact originates in a **decompile of the vendor's own app** — a case that recurs because
several third-party WHOOP projects are decompile-derived.

The line is between the fact and the expression of it:

- **A protocol fact may be re-derived** — a byte offset, field width, enum value, scale factor. It is
  attributed at the point of use, and it ships as an **unvalidated candidate**: decoded and logged,
  never backing a shipped metric, until independent captures from real hardware clear it.
- **The implementation may not be copied** — not verbatim, not transcribed. Nor may string literals,
  assets, or anything else that is authored expression rather than an observation about the wire.

This is long-standing practice, not a one-off. Worked examples already in the tree:

- **`spo2_candidate_82`** (`Interpreter.swift`) — WHOOP 5 v18 byte `@82` read as a strap-computed SpO₂
  percentage, attributed as *"a decompile-sourced decode (gen5.rs `spo2_pct`), reimplemented here as a
  protocol fact with attribution"*. A guard test stops it ever writing `spo2Pct`, and it is still a
  candidate because the cross-device evidence is split.
- **The R22 config opcodes** (`Whoop5Config.swift` / `.kt`) — `SET_FF_VALUE (0x78)` and the flag key
  names, corroborated against *Asherlc/dofek docs/whoop-ble-protocol.md (Android APK decompilation)*
  and validated byte-for-byte against a decrypted HCI capture.
- **The disputed battery opcode** (`Commands.swift`, `Enums.kt`) — a decompile reads
  `GET_EXTENDED_BATTERY_INFO` as 87 where our table says 98. Both readings are recorded and the
  question is settled by probing real firmware, not by picking a source.
- **The MG ECG ("Labrador") packet layouts** (`Whoop5Ecg.swift` / `.kt`, `docs/PROTOCOL.md` §9.1) —
  field order, widths and enum values for `FilteredLabradorPacket` / `RawLabradorPacket`, plus the
  `{revision, arg, padding}` command payload shape, re-derived from static analysis of the vendor's iOS
  client. The four command NUMBERS were already in our own `CommandNumber` table from the whoomp/goose
  work above. Most of it still ships as an **unvalidated candidate**: the decode backs no metric, and the
  fields nobody can attest (the wrist enum's raw values, the progress "timed out" sentinel, the ECG
  sample unit, the packet type byte) are carried raw rather than named. **One exception is now attested
  rather than inferred:** `ControlSignal`'s raw values were also read off the client's enum order, and a
  WHOOP MG (`WS50_r00`, fw `50.39.1.0`) contradicts that reading — `1` stops generation, `2` starts it,
  `0` is refused. The enum now carries the hardware values with the device and firmware named. A
  hardware-observed value is strictly stronger than the inference it replaces, but it is one device.
  The on-strap rhythm classifier's verdict is decoded as a byte and is never presented as a finding —
  NOOP is not a medical device.

And the line held from the other side:

- **`StrainTargetNotifier`** (both platforms) — *"CLEAN-ROOM: this reimplements the BEHAVIOUR only. The
  copy is NOOP's own — NOT WHOOP's decompiled strings."* Behaviour re-derived; the user-facing text
  written fresh.
- **The `LINK_VALID` handshake**, rejected in
  [`docs/BLE_REVERSE_ENGINEERING.md`](docs/BLE_REVERSE_ENGINEERING.md) — its reply payload is a
  literal string lifted from the app. Expression, not a fact about the wire, so it stays out
  regardless of whether the handshake turns out to be real.

## Oura ring (gen 3/4/5) protocol
NOOP's Oura code is **original clean-room** work. The local BLE source
(`Strand/BLE/OuraLiveSource.swift` + `android/.../ble/OuraLiveSource.kt`) and the JVM/Swift-pure
`OuraProtocol` package (`Packages/OuraProtocol/`, `android/.../com/noop/oura/`) were written from
**documented protocol facts only**, cited tersely in `docs/OURA_PROTOCOL.md`. The community
reverse-engineering resources below were consulted as **facts-only references** (byte layouts,
service/characteristic UUIDs, framing and auth shapes); **no RE source code is copied** into NOOP,
except the MIT-licensed `open_oura` parts named below.
- **`open_ring`**: consulted for protocol facts only. Licensed **GPL-3.0**; NOOP copies none of
  its code and is not a derivative work of it.
- **`open_oura`** (Th0rgal/open_oura): licensed **MIT** since 2026 (it carried no license when
  NOOP first cited it). Since 2026-12-10 NOOP adapts parts of it: the Oura hardware-family prefix
  table behind `OuraRingGen.from(hardwareId:)` (Swift) / `OuraRingGen.fromHardwareId` (Kotlin), from
  `crates/oura-protocol/src/device.rs`. Its MIT notice: "Copyright (c) 2026 Thomas Marchand.
  Permission is hereby granted, free of charge, to any person obtaining a copy of this software and
  associated documentation files (the "Software"), to deal in the Software without restriction,
  including without limitation the rights to use, copy, modify, merge, publish, distribute,
  sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is
  furnished to do so, subject to the following conditions: The above copyright notice and this
  permission notice shall be included in all copies or substantial portions of the Software. THE
  SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED." NOOP takes none
  of the Oura models or trained classifiers that repository holds: those are Oura's material, which
  its MIT license cannot grant.
- **`ringverse`**, **`relue`**, **`oura-ring4-ble`**: consulted for protocol facts only. These carry
  **no license**, so NOOP treats them as reference documentation of observed behaviour only and
  copies no code from them.

NOOP reads only the ring's own decoded raw signals and its own open event tags, computes NOOP's
own Charge/Rest, and **never** reads or displays Oura's encrypted readiness or sleep scores. The
documented Oura file-import lane (`Packages/StrandImport/Sources/StrandImport/OuraExportParser.swift`)
remains available as a fallback.

## NOOP Forge: work adopted from other people

NOOP Forge (this fork) takes most of its foundation from [ryanbr/noop](https://github.com/ryanbr/noop) and
its contributors, merged regularly; their credits live in that project's history and release notes.
The people below are credited here because the fork took their work **directly**: from their own forks,
or from pull requests to ryanbr/noop before or without ryanbr merging them. Each adopting commit names the
source and carries a `Co-authored-by` line where the work was taken as code. A pull request to this fork
that lands as submitted is merged with its author's own commits, so it shows as merged; changes the fork
makes to it follow as separate commits.

### Pull requests to ryanbr/noop, adopted directly

| Who | What NOOP Forge took | Source |
|---|---|---|
| [@UtkuDenizAltiok](https://github.com/UtkuDenizAltiok) | Deleted nights listed with recompute and hide; a reminder when the strap has not synced for 3 hours; daily SDNN refuses over-counted or banked beats; wind-down nudge timed from the personal sleep need; skin temperature shown once and in the reader's unit; "Building" and "Push" translations | ryanbr/noop#2660, #2661, #2722, #2906, #2899, #2904, #2897 |
| [@kavemang](https://github.com/kavemang) | Typed sleep marks through Shortcuts; DST day-membership tests; cheaper gravity witness; a saved workout edit shows before the rescore finishes | ryanbr/noop#2651, #2694, #2705, #2706 |
| [@paradix86](https://github.com/paradix86) | Italian WHOOP export import | ryanbr/noop#2712 |
| [@christophersarmiento](https://github.com/christophersarmiento) | The seeded strap model is stamped only once a scan accepts a strap | ryanbr/noop#2750 |
| [@JohanStefanes](https://github.com/JohanStefanes) | The one-shot buzz on a WHOOP 5/MG no longer sends RUN_ALARM (hardware-tested) | ryanbr/noop#2797 |
| [@fadkeprasad](https://github.com/fadkeprasad) | Power saving's cadence holds for automatic sync triggers | ryanbr/noop#2837 |
| [@spidervirus](https://github.com/spidervirus) | Startup zero heart rate dropped from realtime frames and HR buckets | ryanbr/noop#2840 |
| [@goodgord](https://github.com/goodgord) | Sleep runs are no longer merged across a data gap | ryanbr/noop#2849 |
| [@msff](https://github.com/msff) | The Mac menu-bar label redraws only when what it shows changes | ryanbr/noop#2889 |
| [@andynilson](https://github.com/andynilson) | Charge and Effort translations; day labels keep their own day west of UTC; the WHOOP 5.0/MG optical base is read as signed | ryanbr/noop#2878, DX23876/noop_forge#171, #172 |
| [@matthiasthomas](https://github.com/matthiasthomas) | Explore's two-week range widens instead of jumping to all time; sleep efficiency shown as a percentage everywhere; Rest works as an outcome in What works without an export | ryanbr/noop#2920, #2939, #2940 |
| [@andremiliano](https://github.com/andremiliano) | The trends report fits the phone's screen | ryanbr/noop#2925 |
| [@newideas99](https://github.com/newideas99) | The strap clock readout no longer scans the whole log on every redraw | ryanbr/noop#2946 |
| [@xdozh](https://github.com/xdozh) | The WHOOP 4.0 clock is set one command at a time and read back, and the first sync waits for it (design, rebuilt in the shared core) | ryanbr/noop#2976 |

### Pull requests to this fork

| Who | What NOOP Forge took | Source |
|---|---|---|
| [@rome6](https://github.com/rome6) | The on-open Health Connect catch-up and an import asked for by hand became one guarded runner: it cannot overlap itself, it ends the import's progress even when the read fails, and it answers with a named outcome instead of a boolean | DX23876/noop#56 |
| [@rome6](https://github.com/rome6) | Steps leave out swims, rides and rows; a confirmed activity suggestion gets its Effort from the strap; the online food search falls back to the search index; Back, the country picker and tab contents on Android; AgeLess counts Health Connect workouts | DX23876/noop#74, #75, #76, #77, #78, #79, #90 |
| [@rome6](https://github.com/rome6) | Android asks the core off the main thread at launch and in the connection service; Today opens on its last rings and tiles and reads its sparklines over their own window; AgeLess compares the exact age, to the fraction of a year; any yes/no journal entry can be set to "No by default" | DX23876/noop#115, #116, #117, #118, #121 |
| [@rome6](https://github.com/rome6) | On Android every workout can be edited and deleted: confirmed activities count as the wearer's own, editing an imported session replaces it instead of adding a duplicate, and imported GPX, TCX and FIT files can be removed | DX23876/noop#120 |
| [@59n](https://github.com/59n) | Rebuilding the HRV history in Apple Health writes each night under the key the regular write-back uses, so a rebuilt night holds one SDNN value instead of two | DX23876/noop#55 |
| [@sondrealf](https://github.com/sondrealf) | A Today card with the whole day's heart rate, last night's sleep band and the day's workouts, opening the Deep Timeline | DX23876/noop#58 |
| [@sondrealf](https://github.com/sondrealf) | A HealthKit query that never answers is stopped after two minutes, so the Apple Health sync finishes instead of reading "Syncing" until the app is killed | DX23876/noop#110 |
| [@pilleuspulcher-blip](https://github.com/pilleuspulcher-blip) | The home-screen widgets read Rest and Effort from today's row while Charge carries yesterday's score; CameraX on 16 KB-aligned pages | DX23876/noop discussion #57 |
| [@magnetarQ](https://github.com/magnetarQ) | WHOOP 4.0 protocol work: event 29 (the strap condition report) decoded, R11 read as four slots of two 50-sample lanes, the v24 @35, @36, @19 and @86 fields kept once a second, heart rate without beats kept out of Effort, stress and workouts, v24 table rows documented, the v24 @68 and @70 words shown not to be red and infrared samples, the v24 @79 optical preset and clip flags, the @86 byte told apart as a percentage or a status byte, event 32 read as the wear detector's report, a successive-difference correlation line in the nightly HRV log, and the analytics and core package tests on Linux, the 04:00 day boundary kept across daylight-saving changes, a faster daily analysis that skips reads nothing used, heart-rate and gravity samples read through a cursor, and a diet test that no longer fails after midnight, a day whose sensor read failed kept instead of scored on nothing, a restored backup swapped in with one rename, R-R intervals read through a cursor, step totals that follow a corrected workout file, a Deep Timeline that steps by calendar day and leaves out the @80 control word and legacy temperature counts, workout weeks counted from local midnights, test fixtures for every time zone, per-second samples written 32 rows at a time, rejected history frames parsed once, recalibrated baselines cut by day number, one day of each card kept in the iPhone's tab cache, and a bell that follows the inbox on Android, the v25 record read as an optical window instead of movement, the v24 wear-sensor words no longer shown as blood oxygen, one edited workout scoring only its own days, a workout file's heart rate and steps that follow the file, the body clock's hours placed at their middle, and a weekly goal test that passes on every weekday. Merged with its commits; the fork added the log line for a strap that sends v25 only | DX23876/noop_forge#102, #103, #104, #105, #106, #107, #112, #135, #136, #138, #144, #145, #147, #148, #149, #150, #156, #157, #158, #159, #160, #161, #162, #163, #164, #166, #167, #168, #169, #170, #173, #177, #178, #182, #183, #184 |
| [@vkashyap13](https://github.com/vkashyap13) | Workout suggestions refresh after a strap sync; one Rest score per night on Today and Sleep, a progress card while scores are worked out again, the sleep need on the Sleep page and clearer answers to a found workout. Merged with its commits; the fork put the score rule into the shared read, tied Android's card to the core's own status and kept the quick choice of sport | DX23876/noop_forge#95, #179, #180 |
| [@vishk23](https://github.com/vishk23) | The 5.0/MG blood oxygen readings kept in a table of their own, and one vocabulary for sleep stage names. Merged with its commits; the fork leaves the unconfirmed 4.0 byte out of the table | DX23876/noop_forge#174, #175 |
| [@Partixel](https://github.com/Partixel) | Android notifications on the wrist: other apps' notifications per app and channel with their own buzz pattern (once, until tapped, until dismissed), calls before messages, quiet hours that start before bedtime and end at the smart alarm or the confirmed wake, a Do Not Disturb rule, the WHOOP 4.0 buzz count. Merged with its commits; the fork moved the rules into the shared core afterwards | DX23876/noop_forge#124 |
| [@cmiami](https://github.com/cmiami) | Coach model lists on Apple and Android from one shared catalogue in the core, with search, daily checks and a notice for new models; OpenAI requests through the Responses API, so reasoning models can use the coach's tools. Merged with its commits; the fork kept older models usable and made "the newest model" follow its own family | DX23876/noop_forge#151, #152 |
| [@garvit-pandia](https://github.com/garvit-pandia) | "Calm me" on Android ends after three minutes and slows its pace as planned: the session time comes from a clock instead of a sum that stayed at zero above 60 bpm | DX23876/noop_forge#146 |
| [@jmwhelan](https://github.com/jmwhelan) | A goal to lose or gain weight can start at a typed weight or on an earlier day, whose weigh-in is looked up, and can be changed later on Android too. Merged with its commit; the fork added the check that the start fits the target, pounds in the Android editor and a pace judged from the current weight | DX23876/noop_forge#155 |

### Testers

| Who | What NOOP Forge took | Source |
|---|---|---|
| Pilleus | A hand-written German pass over the Android and Apple catalogues, correcting mistranslations an automatic pass had left behind | Report to the fork's testers, 2026-11-19 (no GitHub account, so no `Co-authored-by` line) |

### Other forks and projects

| Who | What NOOP Forge took | Source |
|---|---|---|
| [@ayiskakov](https://github.com/ayiskakov) | Offload data-loss paths closed; the link is ended when Bluetooth powers off; an off-wrist empty offload is no clock fault; deep sleep held back after onset; a data delete is not undone by a re-score; the trained sleep-stage model and its sleep-lab fit (`SleepStagerTrained`, Lab "Sleep stages (test)") | [ayiskakov/noop](https://github.com/ayiskakov/noop) |
| [@Iskrata](https://github.com/Iskrata) | WHOOP's absolute skin temperature stored as such on import; beat-to-beat intervals written to Apple Health; nightly vitals stamped inside the night | [Iskrata/noop](https://github.com/Iskrata/noop) |
| [@gdorgian](https://github.com/gdorgian) | Liquid clocks stand down once the liquid stops moving; a short last stretch that continues the night is kept | gdorgian/noop |
| [@mohamedchnafy-ds](https://github.com/mohamedchnafy-ds) | Weekly sets per muscle against the research band (idea); recent naps in the coach's context | [mohamedchnafy-ds/noop](https://github.com/mohamedchnafy-ds/noop) |
| [@CreasyBear](https://github.com/CreasyBear) | A lost stretch of an ECG is as long as the strap's own clock says; beats marked on the strip, the time between beats and the comparison of two readings (ideas) | [CreasyBear/goose](https://github.com/CreasyBear/goose) |
| [@shajidahmed](https://github.com/shajidahmed) | A config read-back never confirms with the first byte of a longer value | [shajidahmed/pulsekeep](https://github.com/shajidahmed/pulsekeep) |
| [@abhilashvadnala](https://github.com/abhilashvadnala) | The day cycle opens on an early bedtime and closes long gaps at midnight | [abhilashvadnala/noop](https://github.com/abhilashvadnala/noop) |
| [@reinmaker](https://github.com/reinmaker) | A split night's consistency is scored at its last wake | [reinmaker/noop](https://github.com/reinmaker/noop) |
| [@Billytheking954](https://github.com/Billytheking954) | The rollback copy before a restore reads through the WAL | Billytheking954/noop-whoop- |
| [@J-Gur](https://github.com/J-Gur) | Health Connect permissions for distance and VO₂ max | [J-Gur/noopjg](https://github.com/J-Gur/noopjg) |
| [@rntcruz23](https://github.com/rntcruz23) | A clear message when the strap never answers a connect | [rntcruz23/noop](https://github.com/rntcruz23/noop) |
| [@bartmuskala](https://github.com/bartmuskala) | One resolver for the maximum heart rate (modelled on theirs) | [bartmuskala/noop](https://github.com/bartmuskala/noop) |
| bogaczcyprien-svg | Respiratory rate off the 0.25 s resample grid | [bogaczcyprien-svg/noop](https://github.com/bogaczcyprien-svg/noop) |
| [@zacharyedwardbull](https://github.com/zacharyedwardbull) | Smart trainer control over FTMS: op codes, feature bits and field widths checked against pycycling (MIT, Copyright (c) 2020 Zachary Bull); no code copied | [zacharyedwardbull/pycycling](https://github.com/zacharyedwardbull/pycycling) |
| aansun | Off-wrist stretches cut out of a kept sleep run | [aansun/PHMNoop](https://github.com/aansun/PHMNoop) |
| denismanulov | An offload data-loss path | [denismanulov/reNOOP](https://github.com/denismanulov/reNOOP) |
| [@platypus45](https://github.com/platypus45) and the Domestique contributors | 179 indoor rides of the Training Studio's session library: the interval structures only, chosen by the library's limits and rewritten; the 24 workouts Domestique imported from other projects were left out | [platypus45/domestique](https://github.com/platypus45/domestique) at `7c8d54f6e`, Apache-2.0 |
| [@jandroav](https://github.com/jandroav) | Volume limits per kind of run: threshold running near a tenth of the week, repeats of about five minutes at most (idea, no code) | [jandroav/vtrain](https://github.com/jandroav/vtrain), Apache-2.0 |
| meta1971, OpenStrap | Real sub-seconds in the WHOOP 5/MG SET_CLOCK; the full MG ECG reading (OpenStrap, MIT) | [meta1971/noop-mg-ecg](https://github.com/meta1971/noop-mg-ecg), OpenStrap |

### Formulas for race planning

The endurance models in `Packages/StrandTraining/Sources/StrandTraining/Endurance/` rewrite parts of three MIT-licensed
projects in Swift. Their own test values are the expected values of the tests here.

| Project | What NOOP Forge took | Source |
|---|---|---|
| virtual-cyclist, Copyright (c) 2025 glandais | The forces on a rider, air density by height, corner speed and the backward braking pass (`RideModel`) | [glandais/virtual-cyclist](https://github.com/glandais/virtual-cyclist) at `de4b126` |
| ai-running-coach, Copyright (c) 2026 ai-running-coach contributors | The coefficients and continuation of Kay's pace on slopes (`GradientPace`), comparing hills at equal pulse, the size of night and ground surcharges, the time-limit margin | [mmornati/ai-running-coach](https://github.com/mmornati/ai-running-coach) at `ad6eb93` |
| navigo, Copyright (c) 2026 Thomas | When a rise counts as a climb (`CourseSections.qualifiesForCycling`) | [totorototo/navigo](https://github.com/totorototo/navigo) at `aa2f9d7` |

MIT License, for each of the three: "Permission is hereby granted, free of charge, to any person obtaining a copy of this
software and associated documentation files (the "Software"), to deal in the Software without restriction, including
without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the
Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions: The above
copyright notice and this permission notice shall be included in all copies or substantial portions of the Software. THE
SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES
OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS
BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT
OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE."

Weather for a race day comes from [Open-Meteo](https://open-meteo.com) (data CC BY 4.0). Every screen that shows it says
"Weather: Open-Meteo".

Bundled third-party content is credited separately: the body geometry (MuscleMap,
react-native-body-highlighter) and the ExerciseDB exercise data in
[docs/fork/THIRD_PARTY_NOTICES.md](docs/fork/THIRD_PARTY_NOTICES.md) and the app's Acknowledgements screen,
llama.cpp and the nomic embedding model in [NOTICE](NOTICE). The app's Acknowledgements screen also lists
the people above.

## Other
- **GRDB.swift** (`groue/GRDB.swift`) — SQLite persistence (via Swift Package Manager).
- **MarkdownUI** (`gonzalezreal/swift-markdown-ui`) — renders the AI Coach's Markdown
  replies (via Swift Package Manager).

NOOP contains no WHOOP proprietary code, binaries, firmware, logos, or assets, and
performs no DRM circumvention. It operates only with the user's own device and data.
NOOP is **not a medical device**; all metrics (HR, HRV, recovery, strain, sleep,
SpO₂, temperature) are approximations and not clinically validated.
