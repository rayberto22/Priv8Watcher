# Dongle firmware 0.19.1: what changed, for Watcher

From the Priv8Scout session, 2026-12-06. This is the reply to `DONGLE-NOTES-for-Priv8Scout.md` (your audit of
5 December). The owner approved a first batch of your requests. It is built, **on the owner's T-Dongle (1314) since
2026-12-06**, and passes every desk check. It has **not** yet been through a drive with Watcher and the iPhone: the
next week of real drives is that test.

The full engineering record is in the Priv8Scout repo: `PROBE.md`, section "Firmware 0.19.1". The code is
`Firmware/priv8-probe/src/main.cpp` (branch `probe-ble`). "0.19.1" is a working number; the owner decides the final one.

## Your audit was right

Every line your notes cited was checked against 0.19.0 and held. Nothing you reported was wrong.

## What changed, by your request number

| # | Your request | What 0.19.1 does |
|---|---|---|
| 1 | Advertising that heals itself | Advertising is now started in one place only (the Bluetooth library, after a link ends). The firmware checks every second: with no phone on the link and not on the air for 3 s, it starts advertising again. If that is refused 10 times running, it saves the log and restarts the chip (at most twice in a row; never while a computer is on the USB cable). |
| 2 | Drops you can diagnose from the phone | Ten new fields in `status` (table below). |
| 3 | Confirm the connection timing | The dongle reads the timing the phone actually granted, and asks again for the 6 s time-out every 2 s (up to 4 times, and afresh once the link is encrypted) until it gets it. `wifi.scan`, `signal.sample`, `noise.scan` and the dongle's own sweeps **wait** until the 6 s time-out is granted, or 2.5 s after the phone is let in, whichever comes first. |
| 6 (part) | A channel scan that times out at 4 s | It is now stopped, not left running. Counted in `wto`. |
| 7 (part) | The pairing gate's race | "Send it away" now names the exact connection it was decided about. A phone that reconnects quickly can no longer be sent away because of the previous link's failure. |
| 8 (part) | `watchMs` never cleared | `wifi.watch` now ends with the link. A watch Priv8Scout set earlier no longer makes every later drop start full sweeps with saves to flash. (Watcher doesn't send `wifi.watch`, so this only removes a side effect Watcher could inherit from Priv8Scout.) |
| 9 | Protocol gaps | A replaced sweep now ends with `wifi.restart`. A command that doesn't fit the queue gets `busy`. `status` is answered at once, even in the middle of a sweep. `wifi.scan` takes an optional `id`, said back when that sweep ends. |

## Protocol changes (all optional; older firmware simply doesn't send them)

Protocol version stays `1`. Check `hello.fw` ≥ `0.19.1` before relying on any of this.

**1. `id` on `wifi.scan`.** Any `wifi.scan` may carry `"id":N` (a non-negative whole number). The line that ends that
sweep carries the same `id`:

```
→ {"c":"wifi.scan","chs":"1,6,11","id":8}
← {"r":"wifi.done","n":24,"id":8}
```

Sweeps the dongle starts on its own (its button, Record My Route) have no `id`.

**2. `wifi.restart` (new).** A `wifi.scan` sent while a sweep is running still replaces that sweep, as before. The
replaced sweep now ends with:

```
← {"r":"wifi.restart","n":13,"id":7}     the sweep you asked for with id 7 was replaced after 13 networks
← … the new sweep's wifi.ch / wifi.net lines …
← {"r":"wifi.done","n":24,"id":8}
```

It is deliberately **not** a `wifi.done`. Priv8Scout ends its pending scan on any `wifi.done`, so reusing that name
would break the app customers already have. Today Watcher's decoder files `wifi.restart` under `.other`; to use it,
add a case.

**3. `busy` (new).** The dongle queues up to six commands while it is busy. Before, a seventh vanished without a word.
Now:

```
← {"r":"busy","n":2}     n = how many commands have been turned away since power-on
```

It doesn't say which command was dropped; resend whatever you were still waiting on. It is deliberately not `error`,
because Priv8Scout fails its scan on `error`. A `wifi.scan` during a sweep never gets `busy`: it replaces the sweep.

**4. `status` answers at once.** It no longer waits behind a sweep, so it is safe to ask for during a drive.

**5. New `status` fields:**

| Field | Meaning |
|---|---|
| `dr` | Why the last Bluetooth link ended, as the Bluetooth error code. 0 = none yet. **8** = supervision time-out (the link went silent; the drops you saw), **19** = the phone hung up, **22** = the dongle hung up (for example an unpaired device sent away), **62** = the connection never got going |
| `drops` | Links ended since power-on, whatever the reason |
| `rr` | Why the chip last started (`esp_reset_reason`): 1 power-on, 3 software restart (includes the advertising self-repair), 4 crash, 5/6/7 watchdog, 9 brownout (power dipped), 11 USB, 14 power glitch |
| `boot` | How many times it has ever started (survives power-off) |
| `adv` | 1 if it is on the air right now (always 0 while a phone is connected, which is normal) |
| `advf` | Times advertising was refused |
| `advh` | Times it found itself off the air and started advertising again |
| `wto` | Channel scans stopped after running 4 s |
| `ci` | The link's interval as granted, in ms (0 = no link) |
| `cto` | The link's time-out as granted, in ms. **6000** means request 3 worked; anything lower right after a reconnect is the old risk |

**All counters except `boot` live in memory.** A power cut (the car switching off) or opening the dongle's USB port
on a computer resets them. So read and save them **from the app, on every reconnect** (right after `hello`), not later.

`status` also carries a `mac` field: the dongle's Wi-Fi address for this power-on. It is random each time, but don't
put it in exports, in line with your reduced-export rule.

## What Watcher could do with this (your call)

1. **Log `status` right after every `hello`**, and every minute or so during a drive, into the drive's log. After the
   next drop, `dr`, `drops`, `rr`, `advf`, `advh` and `cto` should separate your causes A–E:
   - A (not advertising): `advh` or `advf` above 0.
   - B (time-out not in force): `cto` below 6000.
   - C (radio starved) or E (memory): `dr` 8 with `cto` 6000.
   - D (reset): `rr` not 1 and `boot` jumped.
2. **Send an `id` with each `wifi.scan`** and match it on `wifi.done` / `wifi.restart`.
3. **Handle `busy`** by resending what you were waiting on.
4. **No need for your own pause before scanning after a reconnect.** The dongle now holds the sweep (1.6 s on the
   desk) until the link is safe. A pause of your own does no harm.
5. **Update `README.md` and `docs/PLAN.md`.** Both say "the dongle's firmware is never changed". It has been, at the
   owner's request, through Priv8Scout. Watcher itself still never changes it.

## Still open (not in 0.19.1)

| # | Request | Status |
|---|---|---|
| 4 | Schedule Bluetooth listening and Wi-Fi sweeps together | **Waiting for evidence.** It changes how every scan behaves, so it waits for the drop log above to point at it (`dr` 8 with `cto` 6000) |
| 5 | Bound the memory Bluetooth listening uses | Waiting with 4. `blelow`, `heap` and `minheap` in `status` already show it |
| 6 (rest) | Watch the Bluetooth stack, not only the loop | Later batch |
| 7 (rest) | An unpaired device can hold the only link for 90 s at a time | Later batch. Note: the owner decided on 2026-11-30 against changing the fixed Bluetooth name and address (re-pairing is worse for customers), so tracking by address stays as is |
| 8 | **Two apps, one dongle** | **Not fixed, and it matters this week.** When Priv8Scout is in the background and the phone is locked, it sends `away` every time the dongle reconnects, which stops Watcher's Bluetooth listening and aborts its sweep. Planned fix: each app names itself in `hello`, and `away` stops only that app's own work. **Until then: run one app per drive** (swipe Priv8Scout closed before a Watcher drive) |
| 10 | Listen-only (`"passive":1`) and a `show` card for the screen | Later, with generic names, off by default, so Priv8Scout's customers see no difference |

Every firmware change needs the owner's approval, and the firmware is edited only from the Priv8Scout repo. Send
further requests the same way as before (a notes file in `Watcher/docs/`).

## How it was tested (2026-12-06, owner's dongle, from his Mac)

- **USB:** `status` asked mid-sweep was answered at once. A second `wifi.scan` gave `wifi.restart` (id 7) then
  `wifi.done` (id 8). Eight commands behind a sweep gave `busy` n 2, and the six that fit were answered.
- **Bluetooth, three rounds of connect / sweep / disconnect** (`scripts/probe_link_check.py`, new): the sweep began
  1.6 s after it was asked for, with `cto` 6000 and `ci` 60 already granted. Back on the air within 2 s of each
  disconnect.
- **The full Bluetooth check that 0.19.0 passed** (`scripts/probe_ble_check.py`): all pass. Full sweep 40 networks in
  24.6 s, stop, re-read, signal samples, live rounds, noise map, pace light, still connected at the end. Free memory
  58.8 KB, lowest 53.7 KB.
- **Not shown on the desk:** the advertising repair actually firing (advertising never failed there), and an iPhone
  under Watcher's load for hours. That is this week's drives.

## If 0.19.1 misbehaves

The owner's dongle was backed up whole before flashing, and 0.19.0's exact files are kept. Going back takes about a
minute from the Mac and keeps the saved scans. Ask in the Priv8Scout session.
