---
title: How it works
description: Work and rest tracking, the recovery gauge, firmness and Smart Pause.
---

## Work and rest

Every 5 seconds the app reads the system idle time.

- While working, idle time at or above the rest threshold (5 minutes by default) switches to
  resting. The rest is back-dated to the last input, so the counter is accurate.
- While resting, any new input starts a fresh work block.
- Short pauses (reading, thinking, a quick chat) stay inside the block.
- Sleeping the Mac counts as idle.

After 25 minutes of continuous work (configurable) a notification fires, then repeats every
10 minutes until you rest.

## Reminders

Each headline is one activity picked from categories you can turn off (move, eyes, drink, air,
breathe, people, enjoy, home, mac), plus your own lines such as medication. Never the same as the
last two, outdoor ones only in daylight, coffee not after 16:00.

## Recovery gauge

The arc fills with work and unwinds from the first idle seconds, at a rate where the rest the block
deserves brings it to empty. Return before the threshold and the block continues. With "Carry
unfinished rest into the next block" on, a longer block needs a proportionally longer rest.

## Firmness

- **Gentle**: one reminder per block, calm heartbeat.
- **Normal**: repeats on your interval and blinks in the warning.
- **Firm**: repeats every 5 minutes.
- **Automatic** (default): earned from the last 7 days. 90% on time means Gentle, 40 to 89 Normal,
  15 to 39 Firm. Below 15 the app steps down to Gentle and asks once instead of nagging.

A break is on time when a rest starts within 5 minutes of the limit, half when within 15.

## Smart Pause

Holds reminders, sound and blink while the camera or microphone is in use, the screen is shared, or
a fullscreen app is in front (off by default). A break that comes due during the pause is delivered
the moment it ends, as "Call over · Walk a little". Focus modes are not detected, since macOS reveals
them only to apps with Full Disk Access.

## Stats

The first tab of the window (⌘S): today as a timeline of focus, rest and walking with skipped breaks
marked, the week as bars, or the month as a calendar tinted by on-time share. History lives in
`~/Library/Application Support/BreakReminder/history.json`: daily totals for 62 days and break
events for 14 days.
