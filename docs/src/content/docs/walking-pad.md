---
title: Walking pad
description: Connect a Bluetooth walking pad so walking counts toward your work limit and stats.
---

Break Reminder connects to Bluetooth walking pads that speak the standard Fitness Machine Service
(FTMS). It is tested with a Tecofit CP-6380 (advertises as `FS-EE6412`).

## Connect

1. Enable **Walking Pad** in Settings and allow Bluetooth when macOS asks.
2. Wake the pad, then pick it from the nearby list.

The app reconnects whenever the pad wakes up.

:::caution[One connection per pad]
A pad accepts one connection at a time. While Break Reminder is connected, the pad's phone app
cannot connect. Turn the toggle off to release the pad.
:::

## What changes while you walk

- **Longer work limit.** Walking stretches the limit by a factor (2× by default, 1 to 4).
- **Walking icon** in the menu bar instead of the heart or dot.
- **Stats.** Walked time, distance (fixed 0.75 m stride), steps and a walking streak (10 minutes
  minimum a day), plus walking on the day timeline.
- **Reminders.** When a pad is connected, the reminder offers a Start Walking button. Starting the
  belt clears the reminder and counts the break as followed.

## Hotkeys

Global shortcuts start or stop the belt and change speed, with no Accessibility permission.
Defaults: ⌃⌥⌘Space (start or stop), ⌃⌥⌘↑ and ⌃⌥⌘↓ (faster and slower). Change them in Settings ›
Walking Pad, along with the speed step and the top speed.

:::note[The 3-second countdown]
After a start command the belt waits about 3 seconds (the pad's own 3-2-1 countdown) before it moves.
The pad does this on its remote too, and apps cannot skip it: the app's own delay is under 0.1 s.
:::
