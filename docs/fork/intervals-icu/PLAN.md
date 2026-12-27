# intervals.icu lane (decided 2026-12-18)

The wearer connects their own intervals.icu account with the personal API key from intervals.icu
Settings › Developer Settings (HTTP basic auth, username `API_KEY`, password the key, per the official
OpenAPI spec at `https://intervals.icu/api/v1/docs`). No OAuth: an OAuth client secret cannot live in an
open-source app without a server. Off until the wearer connects. For every wearer, iPhone and Android, all
logic in the shared core, Android Kotlin only for settings UI, key storage and scheduling.

Names: everything is `IntervalsICU…` (types, files, folders) so it never collides with the existing
`IntervalLibrary` / `IntervalTemplate` (interval training).

## Four directions

1. **Wellness up.** One record per local day, `PUT /api/v1/athlete/{id}/wellness-bulk` (array of
   `Wellness`), only fields that have a value AND that the wearer left switched on, never nulls, so
   nothing the wearer typed in intervals.icu is overwritten.
   - Day convention: the night that ended on the morning of day D belongs to D (intervals.icu's own
     convention for sleep). Steps and the day's weigh-in belong to the day they happened and are sent
     the following morning (partial update of yesterday's record).
   - Fields, default on: `hrv` (Forge nightly RMSSD in ms; check that the stored value is RMSSD, never
     send SDNN as `hrv`), `restingHR`, `sleepSecs` (time asleep, not in bed), `sleepScore` (Forge Sleep
     0-100), `avgSleepingHR` (when Forge has it), `spO2`, `respiration`, `weight` (kg, only a real
     weigh-in that day, never a trend value), `steps`.
   - Default off: `readiness` (Forge Recovery 0-100, labelled "Recovery als Readiness"), `kcalConsumed`
     (from the food diary).
   - Never: `ctl`, `atl`, `rampRate`, any load (intervals.icu computes them; Forge Strain is not their
     training load), journal, mood, cycle.
   - Modes (wearer picks): **Automatic every morning** (after the day's analysis has finished on the
     phone; covers yesterday and today) or **On button press** (default), which shows a preview of exactly
     the fields and values that will go, then sends. A manual "send last 7 days" from the preview too.
2. **Workouts up.** A Forge workout (strap or native session, with the strap heart-rate trace) goes up as
   a FIT file, `POST /api/v1/athlete/{id}/activities` multipart `file`, with `external_id`
   `forge-<stable workout id>`, `name`, `device_name` "NOOP Forge". Mode as above: automatic after a
   workout is saved, or a button "An intervals.icu senden" on the workout. Imported workouts that came from
   intervals.icu are never sent back. intervals.icu de-duplicates by file hash; Forge also stores the link.
3. **Activities down.** `GET /api/v1/athlete/{id}/activities?oldest=…` then
   `GET /api/v1/activity/{id}/file` (original file) into the existing activity-file import
   (FIT/TCX/GPX), source namespace `intervals`, so canonical-session fusion and Training Load see them.
   Skip: activities whose `external_id` starts with `forge-` (our own uploads), `source == STRAVA`
   (intervals.icu cannot hand out Strava files; say so on the settings page), anything already linked.
   Window: first run 90 days, afterwards since the last run. Automatic (with the app's daily refresh) or
   on button press.
4. **Plan down.** `GET /api/v1/athlete/{id}/events.json?oldest=today&newest=today+13&category=WORKOUT&resolve=true`.
   Each planned workout becomes an `IntervalTemplate` the interval start sheet offers ("aus intervals.icu",
   today's first) when its steps can be expressed with Forge's blocks and heart-rate targets; Forge guides
   by heart rate only. A workout with only power or pace targets is listed with its name, duration and
   description but not guided. `workout_doc` is untyped in the spec, so the parser is defensive and tested
   against real samples; anything it cannot read falls back to "listed, not guided". Entries Forge put on the
   calendar itself (direction 5) are left out.
5. **Planned sessions up** (training overhaul S5.1, 2026-12-23).
   `POST …/events/bulk?upsertOnUid=true` puts the followed Studio plan's sessions of the next 14 days on the
   calendar, each with a FIT workout file for its steps; `PUT …/events/bulk-delete` takes off what left the plan.
   Its own switch `sendsPlannedSessions`, off by default. Switching it on opens the preview; only Send under it sets
   the switch and sends. After that every automatic run (after an analysis pass, at most every three hours) sends
   what changed. Switching it off can take Forge's entries from today on off again. Each session has a fixed uid
   (`forge-plan-<plan>-<week>-<session>`), so a second send changes the entry instead of adding one; the ledger
   (kind `planOut`) keeps the event id and a hash, so an unchanged session is not sent again. Entries Forge did not
   make are never touched, days before today neither. Not yet tried against the live service.

## Storage

- API key: iOS Keychain, Android the same encrypted storage the Hevy key uses. Never in a backup, never
  logged. Athlete id and switches in ordinary settings (they may go into the backup whitelist only if
  Hevy's switches do).
- One `WhoopStore` migration adds `intervals_icu_link` (kind TEXT: wellness|upload|download|event,
  local_key TEXT, remote_id TEXT, day TEXT nullable, payload_hash TEXT nullable, updated_at INTEGER;
  primary key (kind, local_key)). It is a ledger, not health data: downloaded activities live in the normal
  workout tables under namespace `intervals`.
- Status (last run per direction, last error) like Hevy's status.

## Errors and honesty

401/403: "Schlüssel oder Athleten-ID stimmen nicht". 429: back off, retry next run, never loop.
Network: keep what is pending, retry next run. A failed automatic send is shown once on the settings page
and in the inbox only if it keeps failing for three days. Every send is logged in the ledger, so
"Was wurde gesendet" can list day and fields.

## Out of scope

OAuth, Strava files, changing calendar entries Forge did not make, reading wellness back, sending Strain or
Recovery as load, food and journal (except the opt-in `kcalConsumed`), coach reading fitness/form (later).

## Scope rule

Automatic wellness and workout upload is the second continuous outbound stream after the self-hosted
push, and the first to a third-party service. Accepted by the owner on 2026-12-18 because the shape of
every other exception holds: the wearer's own account and credential, nothing hosted by the project, off
until connected, automatic only if the wearer picks it, the button with preview is the default.
`docs/SCOPE.md` names it.
