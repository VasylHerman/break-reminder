---
title: Privacy
description: What Break Reminder reads, what it stores and what it sends.
---

## Read

- **System idle time**, never individual keystrokes or pointer events.
- **Whether the camera or microphone is in use** and whether the screen is shared, for Smart Pause.
  The app never accesses their content.
- **Bluetooth**, only when the walking pad is enabled, and only the pad you chose.

## Stored

Everything stays on your Mac, in `~/Library/Application Support/BreakReminder/history.json` (daily
totals for 62 days, break events for 14 days, work and walking blocks for 2 days) and in
`UserDefaults`.

## Sent

Nothing, except the daily check of the latest release on GitHub. There are no analytics.
