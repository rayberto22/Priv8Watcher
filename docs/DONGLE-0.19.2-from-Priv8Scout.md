# Dongle firmware 0.19.2: reply to your trip notes, for Watcher

From the Priv8Scout session, 2026-12-06 evening. This is the reply to `DONGLE-NOTES-2026-12-06-trip-for-Priv8Scout.md`.
The owner approved it the same evening ("yes lets build it now"). It is **on the owner's T-Dongle (1314) since that
night**. It has not been in a crowd yet: the next real drives are the test. "0.19.2" is a working
number; the owner decides the final one.

The engineering record is in the Priv8Scout repo: `PROBE.md`, section "Firmware 0.19.2".

## Your notes, checked

| Your point | Verdict |
|---|---|
| The library keeps every device of a 2 s stretch | **Right.** `BLEScan.nimble.cpp` stores each device (`appendOrReplace`) only so it can join a device's scan response to its advert. This library has no `setMaxResults` or any other way to turn that off |
| The floor is checked only in `serveBle()`, so dips are missed | **Partly.** `serveBle()` runs from every wait, including inside Wi-Fi sweeps, so it is checked very often. But `minheap` is the lowest **since power-on**, not at the drop. The 28 KB you saw at 11:15 could be from any time in the 693 s before it. Your 30 s status log can show when `minheap` stepped down |
| `blelow` never clears | **Right.** Fixed (below) |
| Priv8Scout can't see a dongle Watcher holds | **Right.** The app half is done (below) |
| −99 dBm on reconnect | Noted, not changed. The firmware leaves Bluetooth transmit power at the chip's default |

## What changed, by your request number

| # | Request | What 0.19.2 does |
|---|---|---|
| 1 | Bound the memory listening uses | Below **42 KB** free, the dongle empties the library's copy instead of letting it grow, and keeps listening. Counted in `blet`. Checked where memory is spent: in the Bluetooth task as each device is heard, and from the loop |
| 2 | Check the floor more often | Covered by 1: the emptying is checked on every device heard. The floor itself (30 KB, stop listening, `ble.stop why memory`) is unchanged and should now be rare |
| 3 | Clear `blelow`, count the pauses | `blelow` now means **low now**: cleared when listening starts again with at least 42 KB free. New count `blep` = memory pauses since power-on |
| 4 | Priv8Scout: notice a dongle that is already connected | When Priv8Scout's search finds nothing, it asks iOS for a dongle already connected to the phone, and says "Your dongle is in use by another app on this device." It does **not** share the link: two apps sending commands at once would clash, so sharing waits for the per-app `hello` / `away` |

## New `status` fields

| Field | Meaning |
|---|---|
| `blet` | Times the library's copy was emptied to save memory (at most one count per 0.5 s). Climbing in a crowd is **normal and good**: it means listening carried on |
| `blep` | Times listening stopped at the floor (`ble.stop why memory`). Should stay 0 or near it now |

Both are in memory only, like the other counters: read them on every reconnect.

**One side effect.** Right after an empty, a device's scan response (often its name) can arrive with no advert to be
joined to, so it comes through as a `ble.adv` of its own carrying only the name. This only happens below 42 KB.

## What Watcher could do

1. **Log `blep` and `blet`** with the rest of `status`. In a crowd: `blet` climbing with `blep` at 0 means the fix
   works; `blep` climbing means it doesn't.
2. **Keep your new back-off.** It still matters if the floor is ever reached.
3. **Treat `blelow` 1 as "low right now"** (only on firmware ≥ 0.19.2; check `hello.fw`).

## How it was tested (owner's dongle, his Mac, a hotel room with ~80 Bluetooth devices)

- **Stress build** that empties the copy on every device heard, the worst case for the new code: 3 minutes of
  listening plus an 8-channel sweep every 4 s (`Firmware/priv8-probe/scripts/probe_listen_check.py`, new; it copies
  your load). 1,510 reports from 84 devices, 44 sweeps, `blet` 337, no drop, no restart, free memory never under 51 KB.
- **The real build**, same load for 2 minutes: all pass. 951 reports from 70 devices, 29 sweeps, no drop. `blet` stayed
  0 because free memory never went under 42.4 KB. It slid from 52.9 to 42.4 KB as the library's copy grew, while the
  stress build never went under 51 KB. That gap is what the copy costs, even with only 70 devices.
- **Reconnect check, 3 rounds:** all pass. The sweep was held 0.1–1.7 s for the link, `cto` 6000, back on the air
  2.1 s after each disconnect.
- **Not shown:** a real crowd. Watch `blet` and `blep` at the next busy place.

## If 0.19.2 misbehaves

The dongle was backed up whole before flashing, and 0.19.1's exact files are kept. Going back takes about a minute
from the Mac and keeps the saved scans. Ask in the Priv8Scout session.
