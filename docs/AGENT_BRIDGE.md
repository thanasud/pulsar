# Agent bridge

This document is for someone who runs their own receiver for NOOP's self-hosted push and wants a personal
agent (a script, a chat assistant, anything they operate themselves) to read what they ate and to suggest
meals back. It adds three things to [the push protocol](PUSH_PROTOCOL.md), all in protocol **1.1**:

1. the `food` stream: every food diary entry with all nutrients, pushed like the other streams;
2. the `foodScore` stream: the day's nutrition score as the Food page shows it;
3. the **inbox**: NOOP may fetch food blocks an agent left at the same endpoint and show each one in the food
   block preview, where the wearer decides whether to log it.

NOOP ships no receiver, no server and no agent. Nothing here is a NOOP account or a hosted service. Both
parts are Experimental and off by default; the inbox has its own switch and only works while push is set up.

The inbox is the one accepted exception to "never reads data back" in [SCOPE.md](SCOPE.md) and issue #1314
(owner, 2026-12-16, `docs/fork/decisions.md`): food blocks only, only into the preview and never straight into
the diary, only from the wearer's own endpoint, behind its own switch, off by default.

## What NOOP never does

- It never reads health data, settings, commands, URLs, field names or schedules from the receiver. The
  capability list can only narrow the fixed registry, as in protocol 1.0.
- It never writes anything from the inbox into the diary by itself. A block only opens the preview; the
  wearer confirms, edits or drops it there.
- It never accepts anything from the inbox except a food block. Every other kind is discarded.
- It never runs, follows or opens anything an inbox item contains (links, code, instructions).
- It never logs the text of an inbox item, only its id and the reason it was discarded.
- It never sends to another host than the one endpoint the wearer typed. The inbox lives beside it.

## Endpoint and token

The same endpoint and bearer token as the push (`PUSH_PROTOCOL.md`, "Transport and authentication").
HTTPS may go anywhere. Plain HTTP is allowed only to an address that stays off the public internet:

- numeric loopback, RFC 1918 private IPv4, link-local, IPv6 ULA (protocol 1.0);
- since protocol 1.1 also a Tailscale address: `100.64.0.0/10`, or IPv6 `fd7a:115c:a1e0::/48` (already inside
  the ULA range), because WireGuard encrypts the traffic between tailnet devices.

Every cleartext host NAME is refused before any connection, MagicDNS names under `.ts.net` and `.local`
included (owner, 2026-12-16): a `.ts.net` name that Tailscale Funnel publishes is reachable from the
internet, and a name says nothing about where it resolves. Use HTTPS for a MagicDNS name (`tailscale serve`
issues the certificate), or the device's `100.x.y.z` address for plain HTTP. The token is kept in
the Keychain on iPhone and in the Android Keystore on Android and is never logged.

## Versions

NOOP sends `NOOP-Push-Accept-Version: 1.1,1.0`. A receiver that answers `1.0` gets exactly the protocol 1.0
streams and never sees `food` or the inbox; nothing changes for it. A receiver that answers `1.1` may list
`food` and `foodScore` among its streams. Progress is scoped by the negotiated version, so switching a receiver from 1.0 to
1.1 sends one fresh baseline of every stream (receivers upsert, so this is harmless).

## The `food` stream

A replace-window stream (`PUSH_PROTOCOL.md`, "Authoritative rolling-window delivery") over the last 14 local
days. Its batches use the scope `deviceId: "food-log"`, because the food diary belongs to no strap. Absence
means deletion: when an entry is deleted or moved to another day, the next replacement of that day leaves it
out and the receiver drops it.

| Member | Type | Meaning |
|---|---|---|
| `key.day` | string `YYYY-MM-DD` | The local calendar day the entry counts for. Also the window selector. |
| `key.id` | string | The entry's local id; stable across edits. |
| `loggedAt` | integer | When it was eaten, Unix seconds. |
| `meal` | string or null | `breakfast`, `lunch`, `dinner`, `snack` or a meal the wearer named; null groups by time. |
| `name` | string | What was eaten, as shown in the diary. |
| `brand` | string or null | Brand, when known. |
| `foodId` | string or null | The catalogue or custom food it came from; null for a quick calorie entry. |
| `grams` | number or null | Amount eaten in grams; null for a quick calorie entry. |
| `portionLabel` | string or null | The portion as the wearer chose it (`1 cup`), for display only. |
| `origin` | string | How it was logged: `search`, `barcode`, `label`, `coach`, `quick`, `recipe`, `copy`, `online`. |
| `recipeId` | string or null | The recipe or cooked pot it came from. |
| `portionId` | string or null | Groups the ingredient entries of one logged portion of a cooked pot, so an agent can put them back together. Null until the pot feature stores it. |
| `nutrients` | object | This entry's nutrients, see below. |
| `per100g` | object or null | The food's nutrients per 100 g when it was logged; null for a quick calorie entry. |
| `estimatedNutrients` | array of strings | Sorted keys of `nutrients` that were estimated (borrowed from a similar food), not stated by the source. |
| `updatedAt` | integer | Last change of the entry, Unix seconds. |

Nutrient objects map a key to a finite number. The key's suffix names the unit: `_kcal` kilocalories, `_g`
grams, `_mg` milligrams, `_ug` micrograms. Examples: `energy_kcal`, `protein_g`, `carbs_g`, `fat_g`,
`fiber_g`, `sugar_g`, `sat_fat_g`, `salt_g`, `sodium_mg`, `iron_mg`, `iodine_ug`, `vitamin_d_ug`,
`caffeine_mg`. A missing key means unknown, not zero. Keys may be added in later builds; ignore unknown ones.

Daily figures (sleep, recovery, strain, steps, resting heart rate and the rest) are already in the
`dailyMetric` stream; the day's nutrition score is the `foodScore` stream below. The week's and the month's
scores are not pushed: they add up the days' amounts and are worked out from the `food` records. There is no
per-day "complete" flag; the food log decides that by itself and does not send it.

A food day may hold at most 1,000 entries and the 14-day window at most 14,000 (a cooked pot is logged as its
ingredients, so a heavy logger passes the usual 1,000-record window bound of protocol 1.0). A day over its
bound is not sent: the push reports `LOCAL_DAY_TOO_LARGE` for the food stream and the other streams go on.

<!-- example: food-batch -->
```ndjson
{"batchId":"0ddf4f99-8fa1-5976-b6eb-57a3fbe05e87","delivery":"replace_window","deviceId":"food-log","endCursor":null,"protocolVersion":"1.1","recordCount":2,"sourceId":"3a3486dd-5030-4e17-a00d-a781399890f9","startCursor":null,"stream":"food","type":"batch","window":{"endExclusive":"2026-12-17","part":1,"parts":1,"replacementId":"ce9fa8b1-0f54-5078-b3e4-6d44e6a1cb99","selector":"day","startInclusive":"2026-12-16"}}
{"data":{"brand":null,"estimatedNutrients":[],"foodId":"custom:basmati","grams":150.0,"loggedAt":1797420600,"meal":"lunch","name":"Basmati rice, cooked","nutrients":{"carbs_g":42.3,"energy_kcal":195.0,"fat_g":0.6,"fiber_g":0.6,"protein_g":4.1},"origin":"recipe","per100g":{"carbs_g":28.2,"energy_kcal":130.0,"fat_g":0.4,"fiber_g":0.4,"protein_g":2.7},"portionId":"portion-7f3a","portionLabel":null,"recipeId":"recipe-curry","updatedAt":1797420605},"key":{"day":"2026-12-16","id":"e-101"},"type":"record"}
{"data":{"brand":null,"estimatedNutrients":["iron_mg"],"foodId":"custom:lentils","grams":120.0,"loggedAt":1797420600,"meal":"lunch","name":"Red lentils, cooked","nutrients":{"carbs_g":24.1,"energy_kcal":139.2,"iron_mg":3.0,"protein_g":10.8},"origin":"recipe","per100g":{"carbs_g":20.1,"energy_kcal":116.0,"iron_mg":2.5,"protein_g":9.0},"portionId":"portion-7f3a","portionLabel":null,"recipeId":"recipe-curry","updatedAt":1797420605},"key":{"day":"2026-12-16","id":"e-102"},"type":"record"}
```

The receiver acknowledges it exactly as any other batch:

<!-- example: food-ack -->
```json
{"acceptedRows":2,"batchId":"0ddf4f99-8fa1-5976-b6eb-57a3fbe05e87","deviceId":"food-log","endCursor":null,"protocolVersion":"1.1","status":"accepted","stream":"food"}
```

## The `foodScore` stream

The day's nutrition score, the figure the Food page shows for a day (owner, 2026-12-16): a replace-window
stream over the same 14 days, scope `deviceId: "food-log"`, one record per day that has a score. A day with
nothing logged, or with less than a third of the wearer's usual intake so far, has no score and no record, and
a day whose score disappears (its entries were deleted) is dropped by the receiver as usual. NOOP works the
score out on the phone from the food log each time it pushes; it is not stored.

| Member | Type | Meaning |
|---|---|---|
| `key.day` | string `YYYY-MM-DD` | The local day. Also the window selector. |
| `score` | number | 0 to 10. The day's own food scored on the nutrition-quality parts; fish, nuts, pulses and meat, which count over a week, are read over the seven days ending on the day. |
| `provisional` | boolean | The day is today and still being eaten. |
| `uncertain` | boolean | Too much of the energy came from foods NOOP cannot place in a food group (from 30 %). |
| `placedShare` | number | Share of the energy from foods whose group is known, 0 to 1. |
| `processedShare` | number or null | Share of the energy from highly processed foods (NOVA 4), 0 to 1; null when no food knew its class. |

<!-- example: food-score-batch -->
```ndjson
{"batchId":"a2e216e7-e781-5448-9181-ed9fdf84322c","delivery":"replace_window","deviceId":"food-log","endCursor":null,"protocolVersion":"1.1","recordCount":1,"sourceId":"3a3486dd-5030-4e17-a00d-a781399890f9","startCursor":null,"stream":"foodScore","type":"batch","window":{"endExclusive":"2026-12-17","part":1,"parts":1,"replacementId":"44d3c8ff-285d-5d02-8d78-5ffbafd54f38","selector":"day","startInclusive":"2026-12-16"}}
{"data":{"placedShare":0.94,"processedShare":0.12,"provisional":true,"score":6.8,"uncertain":false},"key":{"day":"2026-12-16"},"type":"record"}
```

A 1.1 capability document that accepts food, its score and the daily figures:

<!-- example: capabilities -->
```json
{"type":"capabilities","protocolVersion":"1.1","receiverStateId":"5fc7b9a0-8055-4e49-a308-3a290f98d81a","streams":["dailyMetric","food","foodScore"]}
```

## The inbox

When the inbox switch is on, NOOP asks after each push run, whatever the run's outcome (on iPhone also when
the app opens):

```http
GET <endpoint path>/inbox HTTP/1.1
Accept: application/json
Authorization: Bearer <user-supplied-token>
NOOP-Push-Accept-Version: 1.1
```

`<endpoint path>/inbox` is the configured URL with `/inbox` appended to its path; a query string is kept
(`https://host/push?k=1` asks `https://host/push/inbox?k=1`).

Answers:

- `204`, or `200` with an empty body or no items: nothing waiting.
- `404`: this endpoint has no inbox. Not an error.
- `200` with an inbox document:

<!-- example: inbox -->
```json
{"type":"inbox","protocolVersion":"1.1","items":[{"id":"sugg-2026-12-16-1","kind":"foodBlock","text":"NOOP-ESSEN v1\nRed lentils, dry, 80 g\nBasmati rice, dry, 75 g\nCoconut milk, 100 ml"},{"id":"sugg-2026-12-16-2","kind":"reminder","text":"Drink water"}]}
```

Rules, all enforced before anything is shown:

- At most 256 KiB per answer, at most 50 items per round (the rest are fetched next time).
- `id`: 1 to 128 characters from `A-Z a-z 0-9 . _ : -`. An item without a valid id is ignored and not
  acknowledged.
- `kind` must be `foodBlock`. Every other kind is discarded.
- `text`: at most 32 KiB UTF-8, no control characters except tab, line feed and carriage return. Its format
  is the food block of [FOOD_BLOCK_FORMAT.md](FOOD_BLOCK_FORMAT.md) (defined with the pot feature); NOOP's
  preview reads it, the inbox does not. The text in the example above only illustrates.
- A document or item that carries `command`, `commands`, `endpoint`, `url`, `cadence`, `schema` or `fields`
  is refused: the whole document at the top level, the item otherwise.
- A document with another `type` or `protocolVersion`, or that is not valid JSON, is ignored whole and
  nothing is acknowledged.

Each food block is handed to the preview first; only then is it acknowledged:

```http
POST <endpoint path>/inbox/ack HTTP/1.1
Content-Type: application/json
Authorization: Bearer <user-supplied-token>
```

<!-- example: inbox-ack -->
```json
{"items":[{"id":"sugg-2026-12-16-1","status":"accepted"},{"id":"sugg-2026-12-16-2","reason":"unsupported_kind","status":"discarded"}],"protocolVersion":"1.1","type":"inboxAck"}
```

- `status: accepted`: the block is in the preview (or waiting for it). The receiver should stop offering it.
  A block that arrives while the preview is not open waits in a queue of at most 20 blocks (256 KiB) on the
  phone and is shown when the Food page next opens.
- `status: discarded` with a `reason`: `unsupported_kind`, `invalid_text`, `forbidden_member`, or a reason
  the preview gave (for example `not_food_block`). The receiver should stop offering it.
- An item that is neither (the preview's queue was full) is not acknowledged and comes back next round.

The answer to the acknowledgement is not read beyond its status. If it is lost, the receiver offers the items
again; NOOP remembers the last 500 ids per endpoint, acknowledges a returning id again and never shows it a
second time.

## Errors

Receivers answer errors as in protocol 1.0, with a bounded body NOOP keeps only the code of:

<!-- example: error -->
```json
{"type":"error","protocolVersion":"1.1","code":"registry_mismatch"}
```

## When NOOP pushes

- Android: the background worker after every strap offload and app start, as in protocol 1.0.
- iPhone: when the app opens, after a strap sync, and when iOS grants a background refresh. iOS decides
  when, and how often, background refreshes run; there is no guaranteed schedule. A phone that is not
  opened for days pushes nothing in between.

## Security notes for receiver operators

- Treat the token like a password. Use HTTPS, or HTTP only inside your own network or tailnet.
- Keep `receiverStateId` stable; rotate it when the receiver loses data (see the push protocol).
- The inbox is how your agent talks to NOOP. Anyone who can write to it can put suggestions in front of the
  wearer, so protect it as you protect the token. NOOP still shows every block only as a suggestion.

## Decisions (owner, 2026-12-16)

- The inbox reads data back from the endpoint, which `SCOPE.md` and issue #1314 otherwise exclude for the
  push. It is accepted as the one exception in the narrow form described here: only food blocks, only into the
  preview and never straight into the diary, only from the wearer's own endpoint, its own switch, off by
  default.
- Plain HTTP goes to Tailscale addresses (`100.64.0.0/10`, `fd7a:115c:a1e0::/48`) and to loopback and private
  LAN addresses only. Host names, `.ts.net` included, need HTTPS.
- The day's nutrition score is pushed as the `foodScore` stream.
