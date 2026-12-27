# FORK_GUIDE.md — working in the DX23876 fork

Everything in [`../AGENTS.md`](../AGENTS.md) (ryanbr's guide, which `CLAUDE.md` imports) still applies,
as amended by [`fork/AGENT_RULES.md`](fork/AGENT_RULES.md). `CLAUDE.md` and `AGENTS.md` are kept
**byte-identical to upstream** apart from one line each that points at those rules, so a pull request
back to `ryanbr/noop` never carries fork context as noise. This file holds what is true *here and not
upstream*: where the fork deliberately diverges, how its commits are written, what its CI actually runs,
and how its docs are maintained.

Fork-only documentation lives under [`fork/`](fork/) for the same reason — upstream's `docs/` tree
stays recognisable, and a sync PR never has to explain a file upstream has never seen.

## Commit and attribution conventions

**Commits carry exactly one identity: `DX23876 <176692557+DX23876@users.noreply.github.com>`.**
NOOP is an anonymous project (see "What NOOP is" in `AGENTS.md`); the real name belongs in neither
the author field nor a trailer.

**No commit message may name an AI assistant.** No `Co-authored-by:` naming Claude, Copilot, ChatGPT
or a vendor domain; no `Claude-Session:` backlink; no "Generated with …" watermark. A pushed message
is the one thing that cannot be taken back — GitHub mirrors, caches and quotes it long after any
local edit.

This is enforced, not merely written down, because writing it down demonstrably failed: such trailers
reached `origin/main` repeatedly while the rule already existed.

| Layer | Where | Catches |
|---|---|---|
| `commit-msg` hook | `.githooks/commit-msg` | Before the commit object exists. Enable once per clone: `git config core.hooksPath .githooks` |
| CI job `commit-attribution` | `.github/workflows/source-hygiene.yml` | Anything that bypasses the hook — `--no-verify`, a clone without `core.hooksPath`, the GitHub web editor |

The CI job audits only the commits a push or PR **adds**, and within those, only the ones **authored
as `DX23876`**. History already carries such trailers, including commits inherited from upstream where
they are their own authors' to keep, and a job that audited all of history would be permanently red
and therefore ignored.

The author filter is what makes an upstream sync mergeable: `git merge upstream/main` adds every
upstream commit to the audited range — four of them carry these trailers today — and clearing them
would mean rewriting other people's commits, changing their shas, dropping their signatures and
destroying the ancestry the next sync merges against. Nothing is relaxed for this fork's own work: a
commit authored as `DX23876` is audited exactly as before.

The subject matter is not the target — only authorship. "Anthropic" is a real AI provider this app
integrates (`Strand/AI/AIProvider.swift`), so a message may freely say "add Anthropic streaming".

**Versioning.** `MARKETING_VERSION` in `project.yml` is the single source of truth: the release
workflow, the in-app update check and Android's `versionName` (`forkMarketingVersion` in
`android/app/build.gradle.kts`, Android plan D-2) all read it, so `AGENTS.md`'s "bump both together" is
one edit here; build numbers are independent counters. The fork's
release identity is plain `X.Y.Z` — the numeric version stays numeric everywhere Apple reads it
(`CFBundleShortVersionString`), and the tag and asset filenames carry a `-dx` marker (`vX.Y.Z-dx`,
`NOOP-ios-unsigned-vX.Y.Z-dx.ipa`).

**That suffix is a NAMESPACE, not a quality claim.** Upstream tags `vX.Y.Z` and this repo fetches
their tags into the same space — `v9.3.0`, `v9.3.1` and `v10.0.0` are all ryanbr's and already sit in
this clone — so a bare `v10.1.0` here would collide with the tag they will cut for the same version.
Nothing else carries it: the release title is `NOOP Forge X.Y.Z` (`NOOP AI X.Y.Z` up to 11.8.3), the app reports `X.Y.Z`, and
`VersionCheck.displayVersion` strips it before the update sheet prints it.

Releases up to 9.3.3 were branded "DX Beta" in the tag, title and assets. From 10.1.0 that branding
is gone; it was never a technical distinction, because `publish-ios-release.yml` has always promoted
the release out of prerelease and marked it `--latest` (GitHub's `releases/latest` excludes
prereleases, and the in-app update check reads exactly that endpoint).

## Where this fork diverges from upstream

### The cross-platform parity contract is RETIRED (2026-07-23); Android is back on a shared core (2026-10-25)

Android returns on a shared Swift core ([`fork/android/PLAN.md`](fork/android/PLAN.md)). Phase D restored
`android/` from the upstream merge base on 2026-10-25 and wired the core into every build (D-5). Since
2026-11-01 Room is gone from the app ([`fork/android/CORE-ONLY-PLAN.md`](fork/android/CORE-ONLY-PLAN.md)):
Android stores only in the core's GRDB database through the generated `CoreWhoopDao`, adopts an old Room
file once on first start, restores every Room backup, and keeps Kotlin for Bluetooth transport, Android
services and the Forge Compose UI. The binding rules are in
[`fork/AGENT_RULES.md`](fork/AGENT_RULES.md) ("Android is a shell around the shared core"); the running
state is [`fork/android/STATUS.md`](fork/android/STATUS.md).

Upstream's `AGENTS.md` calls parity the #1 rule. **It does not bind here**: there is no Kotlin twin to keep
byte-identical, because the shared core is one Swift codebase. Byte-identical analytics, platform-neutral
FNV-1a hashing, the `.noopbak` byte-identical whitelist and Room/GRDB schema agreement are **no longer
gates** on a change.

This does not make Apple backups deliberately incompatible. NOOP Forge still migrates upstream
databases forward (`UpstreamStoreUpgradeTests` open upstream 11.5 and 11.7 stores), and
`MigrationTests.testV40DatabaseRemainsReadableByRyanbrV37Migrator` pins the older backwards-reader case.
Going back from a current Forge backup (v77) to current upstream (v47) is not tested, because some
upstream migrations were renumbered when merged. What was retired is the promise that every future
fork change must remain byte-identical to a Kotlin/Room implementation; the fork's Android app now reads
and writes the same GRDB store as Apple.

History (superseded by the return above): the tree was removed on 2026-08-14: `android/` (899 files), `.github/workflows/android.yml`,
and the Android jobs in both release workflows. Nobody here develops it, and a tree nobody builds
only rots — it was still absorbing upstream churn on every sync while never being compiled.

**What that changed elsewhere.** The release pipeline read the version from
`android/app/build.gradle.kts`; it now reads `project.yml`'s `MARKETING_VERSION`.
`publish-ios-release.yml` (named `publish-ios-beta.yml` at the time) had a hard gate asserting the
Android version matched — removed.
`Tools/appchangelog-gen.py` wrote the Kotlin changelog and the Android title strings BEFORE the Swift
entry, so a missing `android/` would have silently stopped the in-app "What's New" from updating —
the Android arms are gone. `Tools/i18n_audit_baseline.json`'s 238 Android entries were dropped
(the iOS section is untouched).

#### Syncing upstream with android/ back (Android plan D-6)

`android/` merges like any other directory. The paths the fork deleted on purpose are listed in
`Tools/android_fork_deleted_paths.txt`; a merge can bring them back as a delete/modify conflict or as a new
upstream file beneath a deleted directory, and the resolver takes the fork's deletion for both:

```bash
git merge upstream/main                     # conflicts as usual
Tools/resolve-android-merge.py              # dry run: what it would remove, which android/ conflicts remain
Tools/resolve-android-merge.py --apply
# resolve the remaining conflicts (Swift, Kotlin the fork edited, docs, workflows) normally, then commit
```

A commit that deletes a path under `android/` adds it to the list in the same commit.

**A new upstream migration needs a bridge pair.** When the merge brings a `registerMigration` the fork
renumbers (upstream `v48-ecg-waveform` runs here as `v81-ecg-waveform`), add the pair to
`UpstreamMigrationBridge.equivalents` in the same merge, after comparing the two bodies. Without it a store
or `.noopbak` from that upstream build no longer opens here: the fork re-runs the step and fails on a
table or column that already exists. The v47/v48 pairs were missed this way from 2026-10-26 to
2026-11-13, so no backup from upstream's 12.1.0 staging build restored. To list upstream identifiers the
bridge does not know yet:

```bash
for f in $(git ls-tree -r --name-only upstream/main Packages/WhoopStore/Sources/WhoopStore/); do
  git show upstream/main:$f; done | grep -o 'registerMigration("[^"]*"' | sort -u
```

An upstream change to a Swift analytics file whose Kotlin twin also changed is still worth reading
for intent — their Kotlin diff often explains what the Swift one is doing.

**Separate and still binding:** biometric storage and scoring stay on-device, with no NOOP server,
account, cloud sync, or telemetry. The only controlled network paths are the configured Coach
provider, source-built inbound Oura history import, manual public-release check, and the opt-in Hevy
strength sync — inbound, with one outbound write the user reviews and sends by hand; see
[`PRIVACY_SECURITY.md`](PRIVACY_SECURITY.md).

### The self-hosted push may read food blocks back (2026-12-16)

`AGENTS.md` (scope) allows #1314's push only one way and says it must "never read data back". The fork
accepts one exception (owner, `fork/decisions.md`): the agent inbox of [`AGENT_BRIDGE.md`](AGENT_BRIDGE.md)
fetches food blocks from the push endpoint's `/inbox`, only into the food block preview and never straight
into the diary, behind its own switch, default off. Everything else an inbox carries is discarded. Plain HTTP
goes only to numeric loopback, private LAN and Tailscale addresses; host names, `*.ts.net` included, need
HTTPS. `AGENTS.md` keeps its upstream wording.

### The AI coach

The coach, its memory and its tools are fork-only; upstream has no equivalent. Design and tool
surface: [`fork/COACH.md`](fork/COACH.md).

### The journal

Fork-only since 13.1 (2026-12-07); upstream keys every answer by its question text. Here every habit is one
entry with a fixed id, a category and a name in each app language, recorded as events with an amount, a time
or a duration. All of it lives in the shared core, so iPhone, Mac and Android behave alike:

- **Catalogue and wordings** (`Packages/StrandCore/Sources/StrandCore/Journal/`): `JournalBehaviourCatalog`
  holds the entries, `JournalBehaviourNames` their names, `JournalWordingTable` maps imported WHOOP question
  texts to entries. An id is never renamed or reused.
- **Storage** (`WhoopStore/JournalEventStore.swift`): `journalEvent`, `journalBehaviour` (per-entry settings),
  `journalWording` (decisions for unknown wordings), `journalStack` (sets) and the derived `behaviourEffect`.
  The old `journal` table is read, never rewritten; `JournalAdoption` moved the older stores in once, with its
  own cursor.
- **Reading**: `JournalObservations` folds old rows and events into one answer per day and entry,
  `JournalPrefill` builds the day's suggestions (feelings are never prefilled, an unconfirmed "like yesterday"
  counts as unknown), `JournalBook` is the page both apps draw.
- **What it went with**: the daily analysis pass stores `behaviourEffect` (`JournalEffectsPass`, adjusted for
  strain, sleep and weekends); screens, the coach and Today's "What works" only read it. The rebuild runs as the
  recipe's `.journalEffects` step.
- **Sources**: food log, workouts, naps, Apple Health and Health Connect fill entries through
  `JournalSources`; a source's events are replaced per day range, a failed read deletes nothing. Zone 2 training
  and the breathing exercise are still answered by hand.
- **Coach**: `JournalCleanupReviewer` (strong model) proposes how to sort unknown wordings and fills the own-entry
  assistant from one sentence; only wordings leave the device, never answers or private entries.
- **Android** reaches all of it through the `journal.*` ops in `Packages/NoopCoreJNI/Sources/NoopCore/CoreJournal.swift`
  (`android/.../core/CoreJournal.kt`); Kotlin draws the screens only.

### CI actually runs here

The fork runs the macOS workflows only around a release, which changes what validates a change:

| Workflow | Covers | Trigger |
|---|---|---|
| `swift-packages.yml` | `swift test` for `Packages/**` on macOS (incl. the fork-only `SemanticMemory` and, since 2026-12-08, the Android core `NoopCoreJNI`) | dispatch; called by `publish-ios-release.yml` before it publishes. **Not on PR or push** (since 2026-10-10): `core-linux.yml` covers push and PR |
| `core-linux.yml` | `Tools/core-linux.sh`: `swift test` on Ubuntu for the 13 Linux-capable packages, the Android core `NoopCoreJNI` included (StrandDesign and MuscleMap need SwiftUI) | PR + push touching `Packages/**`, `Strand/**` and `StrandTests/**` (both linked into the core), `Tools/parity_cases/**`; dispatch; called by the release and testing builds |
| `app-build.yml` | Compile of `Strand` (macOS) + `NOOPiOS` (iOS), **plus `StrandTests` on the macOS leg only** | PR touching `Strand/**`, `StrandiOS*/**`, `Packages/**`, `project.yml`; dispatch; called by `fork-release.yml` before it publishes. **Not on push to `main`** (since 2026-09-30) |
| `tools-python.yml` | The `Tools/` suites (they read product source) + the `Tools/linux-capture` suite with a test-count floor | every PR and push to `main`, no path filter |
| `tools-python-windows.yml` | The `Tools/linux-capture` tests again under Windows console encodings | PR + push touching `Tools/linux-capture/**` |
| `source-hygiene.yml` | Detached doc comments + **commit attribution** (above) | every PR and push to `main` |
| `i18n-coverage.yml` | `Tools/i18n_audit.py --ci`: every offered language complete, no translation that reads English unless the glossary, the allowlist or the shrinking backlog names it, core keys catalogued (see "Localization" below) | every PR and push to `main` |
| `android-screens.yml` | The core's device tests on an emulator, then every page of `docs/fork/pages.json` in every language, scanned for visible English (`Tools/i18n_screen_scan.py`) | dispatch only until its first runs are green; then push with a path filter (the list is in the file) |
| `android.yml` | Gradle debug builds of the full and demo flavours with the shared Swift core (toolchain, Swift SDK for Android and NDK r30 installed first) + the JVM unit tests | PR + push touching `android/**`, `project.yml` (the version name), `Packages/**` (the core), `Strand/**` (app sources linked into `NoopCoreJNI`, the string catalogue) or `Tools/parity_cases/**` (Android plan D-5, D-7) |
| `android-release.yml` | Signed, minified release APK | dispatch; called by `publish-ios-release.yml` |
| `android-signing-check.yml` | Opens the Android release keystore with its password secret, prints the public fingerprint | dispatch only |
| `fork-testing-build.yml` | Testing build (`testing-latest`) for testers; waits for `core-linux` and Android CI before it recreates the release | dispatch only |
| `fork-release.yml` | Older release path: bumps the version in source, gates on `app-build.yml`, `core-linux`, Android CI and `i18n_audit.py --strict`, publishes `v<VERSION>` | dispatch only |
| `publish-ios-release.yml` | Cuts a release: unsigned IPA + universal macOS zip + the Android APK, updates the AltStore source, marks it latest | `workflow_dispatch` |
| `sync-upstream.yml` | Opens a sync PR from `ryanbr/noop` | weekly cron + dispatch |
| `prune-stale-branches.yml` | Deletes branches whose PR merged or closed | weekly cron + dispatch |

**From 2026-11-02 no workflow started on this repository**, because GitHub disabled the workflows on this
fork. The Actions tab then shows "Workflows on this fork have been disabled" with a button to enable them
again, while Settings › Actions still reads enabled; only the owner can press it. While no runs appear, a
push to `main` is checked only by `Tools/local-tests.sh`, the `Tools/` Python tests and the local i18n
audit; check `gh run list -R DX23876/noop_forge --commit <sha>` before calling anything green. (The weekly
schedules ran on Monday 2026-11-02 and were next due on 2026-11-09.)

**`StrandTests` runs in exactly one place in CI** — `app-build.yml`'s macOS leg. Since a push to `main` no longer triggers it, a change to app-target Swift is built for macOS and iOS and its `StrandTests` run **locally before the push**; a release runs the workflow as its gate. `Test Strand` is a later
step in the same job, so a red *build* step silently **skips** the tests rather than failing them. A
red `main` is not a background condition to work around.

**`Tools/local-tests.sh` is that local run, and `.githooks/pre-push` enforces it** (since 2026-10-10). It
diffs against `origin/main` (or a base given as its argument); `Tools/local_tests_select.py` decides the legs:
`swift test` in every changed package **and every package built on it** (read from the `Package.swift`
files), `NoopCoreJNI` whenever a dependency or a `Strand/` or `StrandTests/` file linked into it changes, for
any app or package change the macOS `StrandTests` and the iOS `NOOPiOSTests` on a named simulator, and for a
change to what `android.yml` watches, the Gradle builds and unit tests. On a clean tree that passes, it
records the tree hash and the legs in the git dir. A push to `main` is refused unless every leg the push
needs is recorded for exactly that tree, and unless CI on the commit it builds on is complete, green and
stable: no runs, queued or approval-parked runs are findings, not passes (`Tools/pre_push_ci.py`). A
deliberate exception leaves its reason in history as a trailer in a pushed commit,
`Local-tests: skipped (<reason>)` or `Main-CI: overridden (<reason>)`; the old environment variables alone
only print how.

**Every test suite has a run.** `Tools/test_inventory.py` lists each suite and where it runs (CI job,
`local-tests.sh` leg, release gate) in the generated [`fork/TEST_MATRIX.md`](fork/TEST_MATRIX.md), and fails
when a suite runs nowhere, an entry points at nothing, or an Android test exclusion names a test that does not
exist. A suite that can only run by hand is listed there with its reason.

**Always pass `-R DX23876/noop_forge` to `gh`, or check what it resolved to.** This clone has two remotes
and no `gh repo set-default`, so a bare `gh run list` silently answers about **`ryanbr/noop`** —
where `app-build.yml` is disabled and the last run is old. Reading the upstream answer as the fork's
is an easy and very misleading mistake.

### Localization

**The fork ships exactly the locale set `ryanbr/noop` ships, on both platforms — never a narrower
one.** Apple (the String Catalogs of `Strand/`, `Packages/StrandDesign/`, `NOOPWatch/`,
`NOOPWatchComplications/`, `StrandiOSWidgets/`): `en` source + `de, es, fr, it, pl, pt-PT, ru, zh-Hans,
zh-Hant`. Android (`values-<lang>/`): the same minus `zh-Hant`. The list lives in one place,
`AppLanguageCatalog` (StrandCore) and the Android language picker; `Tools/i18n_audit.py` reads both, so a new
locale is checked from the commit that offers it.

**Every offered language is held to the same bar, per key** (since 2026-12-08, `docs/fork/I18N_CI_PLAN.md`).
`i18n-coverage.yml` runs `python3 Tools/i18n_audit.py --ci <base>` on every push and PR, over the whole tree:

- every key has a value in every offered language, Apple and Android, plural and device forms included;
- no translation reads the same as its **English value** (single words included), unless
  [`fork/i18n/glossary.json`](fork/i18n/glossary.json) keeps that term English in that language,
  `Tools/i18n_allow.json` names the entry with a reason (brand, unit, cognate, owner decision), or
  `Tools/i18n_backlog.json` still lists it. The backlog only shrinks: a new entry fails, and a fixed entry
  must be removed with `--prune`;
- every `String(localized:)` key in the core packages has a catalogue entry, and plain English sentences in
  core source are listed per file and text in `Tools/i18n_core_baseline.json`, which only shrinks;
- a `stale` catalogue entry fails unless its key is still spelled in source.

New UI copy ships translated into all nine languages in the same commit. Work lists for a translator (a
person or an agent) come from `python3 Tools/i18n_audit.py --backlog-export <lang> --out <file>`;
`python3 Tools/i18n_apply.py <file>` writes the answers back in each format's own layout and prunes the
backlog. Before a release, `--strict` checks the same over the whole tree, and the screen scan
(`android-screens.yml`, `Tools/screens/run_ios.sh`) looks for English that only appears at run time.

## Documentation & session workflow

Read this before touching docs, proposing an architecture/feature change, or ending a session
mid-task.

### Source-of-truth precedence

When two sources disagree, higher wins:

1. **Source code** — the current implementation; ground truth for what the system actually does.
2. **[`fork/decisions.md`](fork/decisions.md)** — architectural intent and rationale (the "why").
3. **Topic documentation** — `ARCHITECTURE.md`, `FEATURES.md`, and the rest of the map below.
4. **This file**, `fork/AGENT_RULES.md` and `AGENTS.md` — the working guides.
5. **Session handoff** — `.claude/handoff/<branch>.md`.
6. **Chat context** — anything that exists only in the current conversation.

A doc's claim about current behaviour that conflicts with the source is wrong until proven otherwise
— trust the code and fix the doc; don't silently prefer one without flagging the conflict.

### Documentation map

Upstream docs (shared with `ryanbr/noop` — keep edits here mergeable):

| Doc | Covers |
|---|---|
| [`ARCHITECTURE.md`](ARCHITECTURE.md) | Module map — how the packages and app layers fit together |
| [`FEATURES.md`](FEATURES.md) | User-facing behaviour — what the app does today |
| [`DATA_MODEL.md`](DATA_MODEL.md) | On-device SQLite schema, migrations |
| [`PROTOCOL.md`](PROTOCOL.md) | WHOOP BLE wire protocol |
| [`ANALYTICS.md`](ANALYTICS.md) | Recovery / strain / sleep scoring math |
| [`CONTRIBUTING.md`](CONTRIBUTING.md) | BLE safety contract, design-system rules, recipes |

Grouped, read the specific file when your change touches it:
- **Protocol/BLE detail:** `BLE_REVERSE_ENGINEERING.md`, `OURA_PROTOCOL.md`, `WHOOP5_DEEP_DATA.md`
- **Scoring detail:** `FITNESS_AGE.md`, `RR-OPTIMIZATION.md`
- **Device support:** `DEVICE_SUPPORT_ROADMAP.md`, `DEVICE_DRIVER_ARCHITECTURE.md`
- **Ops/trust:** `PRIVACY_SECURITY.md`, `SAFEGUARDS.md`, `HOMEBREW.md`
- **Reference:** `LIBRARY.md`
- **Platforms:** `IOS.md`, `ANDROID.md` (the shared-core Android app in testing), `CROSS_PLATFORM.md`

Fork-only docs, under [`fork/`](fork/):

| Doc | Covers |
|---|---|
| [`fork/decisions.md`](fork/decisions.md) | Project memory — see below |
| [`fork/COACH.md`](fork/COACH.md) | The AI coach's design and tools |
| [`fork/DETAILS.md`](fork/DETAILS.md) | Long-form reference |
| [`fork/feature-spec.md`](fork/feature-spec.md) | What the Heute screen does (states, data, persistence) |
| [`fork/design/design-spec.md`](fork/design/design-spec.md) | How it looks (colour, spacing, animation) |
| [`fork/design/mockup-today.html`](fork/design/mockup-today.html) | Binding visual reference where text and image disagree |
| [`fork/redesign-briefing.md`](fork/redesign-briefing.md) | Redesign specs |
| [`fork/LIQUID_TODAY_REDESIGN.md`](fork/LIQUID_TODAY_REDESIGN.md) | Approved replacement plan for Liquid Today's hero and surrounding dashboard |
| [`fork/opengym-integration.md`](fork/opengym-integration.md) | Native training: routines, logger, resolved strength history, long-term statistics, settings and accessibility |
| [`fork/LIVE_STRENGTH_WORKOUTS.md`](fork/LIVE_STRENGTH_WORKOUTS.md) | Active-workout lifecycle, tracker selection, Apple Watch and resume |
| [`fork/MUSCLE_ANALYTICS.md`](fork/MUSCLE_ANALYTICS.md) | Public methodology for Muscle Balance, Fatigue and Strength, including limits and imports |
| [`fork/MUSCLE_BALANCE.md`](fork/MUSCLE_BALANCE.md), [`fork/MUSCLE_FATIGUE.md`](fork/MUSCLE_FATIGUE.md), [`fork/MUSCLE_STRENGTH.md`](fork/MUSCLE_STRENGTH.md) | One-page summaries of each muscle view |
| [`fork/EXERCISE_CONTENT_AND_MEDIA.md`](fork/EXERCISE_CONTENT_AND_MEDIA.md) | Exercise identity, instructions and the optional user-initiated media download |
| [`fork/THIRD_PARTY_NOTICES.md`](fork/THIRD_PARTY_NOTICES.md) | Provenance and rights status of exercise geometry, metadata and media |
| [`fork/research/sideload-folder-picker.md`](fork/research/sideload-folder-picker.md) | Why re-signed iOS builds can fail to grant an external backup folder, and the staged fix strategy |
| [`fork/research/openstrap-ecg-adaptation.md`](fork/research/openstrap-ecg-adaptation.md) | OpenStrap's released MG ECG implementation, NOOP's remaining integration gaps, and a source-backed adaptation plan |
| [`fork/research/ecg-ppg-reference.md`](fork/research/ecg-ppg-reference.md) | Actual RR/HRV sources, offline ECG/optical timing validation and proposed durable raw-reference capture |
| [`fork/android/`](fork/android/) | Android on the shared core: `PLAN.md`, `PARITY-PLAN.md`, `CORE-ONLY-PLAN.md`, `STATUS.md` (running state), `INVENTORY.md`, `TESTING.md` |
| [`fork/TESTING-13.0.0.md`](fork/TESTING-13.0.0.md) | What testers check in the 13.0.0 testing build |
| [`fork/AGENT_RULES.md`](fork/AGENT_RULES.md) | Fork rules that override `AGENTS.md` |
| [`fork/releases/`](fork/releases/) | Release notes — `publish-ios-release.yml` reads `fork/releases/v<VERSION>.md` and refuses to publish without it. NOT tag-named: `Tools/appchangelog-gen.py` derives the in-app "What's New" version from the filename |

When you add a doc, file it into the matching group in the same change — this map stays current
because whoever adds a doc updates it, not because of a separate maintenance pass. A fork-only doc
goes under `fork/`; a doc upstream would also want goes beside theirs.

### Working with docs

1. **Read before proposing.** At minimum `ARCHITECTURE.md` and/or `FEATURES.md` for anything touching
   app structure or user-facing behaviour.
2. **Classify a new feature before building it.** Extends an existing feature, replaces one, or is
   genuinely new — update `FEATURES.md` accordingly *before* writing other documentation. That is what
   keeps it current instead of drifting behind what shipped.
3. **Infer from code when docs are silent, and say so.** State it as an assumption ("inferred from
   `Y.swift:Z`, not documented") rather than presenting a guess as documented fact.
4. **Never fork a second source of truth.** Search for a doc that already covers the topic and extend
   it. This is why there is no separate `PROJECT_MEMORY.md`.
5. **Clean up while you're in there.** Remove or mark deprecated whatever your change obsoletes.
6. **Optimise for token efficiency.** Read only the relevant docs; expand into source only when a doc
   is missing, outdated or ambiguous.
7. **Promote durable decisions out of ephemeral spaces.** A handoff file or a chat is never the
   permanent record — once settled, it belongs in `fork/decisions.md` or a topic doc.
8. **Check cross-doc consistency after a merge.** Verify `FEATURES.md`, `ARCHITECTURE.md`,
   `fork/decisions.md` and this file stayed consistent with what merged.

### Project memory vs. session handoff

Two different lifetimes, two different places — don't mix them:

| | `fork/decisions.md` (project memory) | `.claude/handoff/<branch>.md` (session handoff) |
|---|---|---|
| Lifetime | Forever | One branch |
| Holds | Architecture choices and why, ideas deliberately rejected, known tech debt, planned stages | In-progress state for resuming *this specific* branch |
| Tracked in git | Yes | No — git-ignored |
| Read when | "Why is X built this way", "what's worth improving" | Resuming work on this branch |

`fork/decisions.md` is a dated decision log; its purpose ("so a question settled once isn't
re-litigated later") is project-wide, not redesign-only.

### Session handoff — branch-scoped, git-ignored

`.claude/handoff/<branch-slug>.md` (sanitise `/` → `-`), one file per branch. Per-branch rather than
one shared file because this repo runs many parallel worktrees and branches at once — a shared file
would overwrite itself the moment two are in flight. Both `.claude/worktrees/` and `.claude/handoff/`
are in the tracked `.gitignore`, so the behaviour is identical for every clone.

Write or update one before switching sessions mid-task: goal, current status, done, open TODOs,
architecture decisions not yet in `fork/decisions.md`, known risks, the single concrete next step,
and the docs it depends on. **Promote and discard on merge** — the handfile dies with the branch.

## Redesign (in progress)

An iOS/macOS-focused redesign is underway. Specs: [`fork/redesign-briefing.md`](fork/redesign-briefing.md);
visual reference, binding where text and image disagree:
[`fork/design/mockup-today.html`](fork/design/mockup-today.html); durable decisions:
[`fork/decisions.md`](fork/decisions.md).

**Strategy — evolve in place, do NOT fork parallel screens.** The screens are shared `Strand/` code
and `StrandDesign` is already fork-owned, so the redesign edits the existing screens and Palette.
Re-theming happens by changing values behind the frozen `StrandPalette` token API (≈3,170 call sites
update for free) — never hardcode hex at a call site.

**Design rules:**
1. One value, one place. Each metric appears once per screen.
2. No empty tiles. Without data, render nothing — no "—", no placeholder.
3. Colour codes family via the "Signature" `ChartStyle`. Colour only re-skins data encodings
   (rings/charts/scales), never chrome/surfaces.
4. Size codes importance. Exactly one element per screen is clearly the largest.
5. Tabs are places, not actions. The coach hangs on content, not a tab.
6. Units are small, in a secondary colour, exactly once per value. All numbers `.monospacedDigit()`.
7. All trend charts go through Swift Charts.
8. iOS 26 Liquid Glass (`glassEffect`, `.navigationTransition(.zoom)`, Material) is the design language.

**Localization:** see the project-wide "Localization" section above (DE/ES/FR/PT-PT are zero-tolerance
for any new string, redesign included).
