# Smart trainer control

NOOP can hold a power on a smart trainer. This is the only place in NOOP that writes to a machine a person sits on.
It is new and nobody has run it against a real trainer. The page says so.

Decisions: G9 and G39 (control only after the wearer's press), G32 (only what the trainer states). The bar for new
Bluetooth writes is in [`AGENTS.md`](../../AGENTS.md), "Hard rules before you touch these areas".

## Who decides

`FTMSTrainerControl` (`Packages/WhoopProtocol`) decides every byte. The phones carry its actions and hand back what the
trainer sent: `TrainingSensorHub+Trainer.swift` on the iPhone and the Mac, `SmartTrainerLink.kt` on Android (core calls
`trainer.*`). No other code writes to a trainer, and app code holds no command bytes.

## What is written

Only to the Fitness Machine Control Point (0x2AD9) of the trainer whose page is open, with response, one command at a
time. Public Bluetooth SIG specification, Fitness Machine Service 1.0.

| Command | Payload | When |
|---|---|---|
| Request control | `00` | after the press on Start |
| Start or resume | `07` | after the trainer gave the control, or the press on Resume |
| Set target power | `05` + watts, signed 16 bit, little endian | after start and when the wearer changes the watts |
| Pause | `08 02` | the press on Pause |
| Stop | `08 01` | the press on Stop and every way out |
| Reset | `01` | after Stop: gives the trainer back |

Watts are held to the range the trainer states (0x2AD8). A trainer that states none, or does not say that it can hold a
power (0x2ACC), is only read. There is no firmware, calibration, spin-down or simulation command.

## Why it is reversible

The commands change the resistance of the moment and nothing that stays. Reset ends the control and returns the
settings to their defaults. The specification also ends the control with the connection, so a trainer that does not
answer is let go by disconnecting, after 5 seconds. If it still holds then, the page says to unplug it for a moment.

## Never by itself

- The control begins with the press on Start on the trainer page. A press counts once and only for 10 seconds.
- Connecting, coming back after a lost connection, a new step of a session or an app start never begin it.
- A lost connection, the trainer's own stop, its reset, its safety key and a control it takes back end it. Going on needs
  a new press.

## Ways out

| What happens | iPhone and Mac | Android |
|---|---|---|
| Stop, one tap, always visible while it holds | stop, reset | the same |
| Page closed | stop, reset, then the connection ends | the same |
| App leaves the screen | iPhone: stop, reset, within the background time the system gives. Mac: the page stays open behind other windows, so it goes on | stop, reset, when the last NOOP screen is gone |
| Connection lost | control over; the trainer frees itself | the same |
| App quits | stop is sent, then the connection ends with the process | the connection ends with the process |
| App crashes or is killed | the system ends the connection | the same |

`tick` runs once a second from Start until the trainer is handed back: an answer that does not come within 5 seconds
ends a start, and stops and releases the trainer after three failed targets.

After a crash nothing is sent: a new process does not know whether a rider is on the machine. Whether a trainer drops
the resistance when the connection breaks is up to its maker and is part of the open test.

## The record

Every command, answer code, status and refusal is kept with its time, codes unknown to NOOP with their number. The page
shows them in plain words and shares the log. It holds no name, address or measurement.

## Open: the test on a real trainer

Nothing here was tried with hardware. Before the "New, please test" note goes away, on at least two makes:

1. The trainer is found, and its page shows the range its maker states.
2. Start at a low power: the resistance follows and the page names the watts the trainer accepted.
3. 10 watts more and less, several times quickly: only the newest value counts.
4. Pause and Resume. A trainer that cannot pause goes to its lowest power.
5. Stop while pedalling: the resistance is gone within a second or two.
6. The same with each way out: close the page, home button, lock the phone, Bluetooth off, kill the app.
7. Stop or pause at the trainer itself: the page follows and nothing starts again.
8. Start while another app controls the trainer: the refusal is named and nothing is held.
9. Share the log of each run.

To check with it: whether 5 seconds are long enough for an answer (`answerTimeoutS`), and what trainers that hold watts
without being started answer to `07` (`finishStarting`).
