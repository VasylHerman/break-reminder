---
title: Troubleshooting
description: Fixes for missing notifications, missing menu bar item and update problems.
---

## No notifications

Open System Settings › Notifications › Break Reminder and allow alerts. Send Test Notification in
Settings › Reminders checks the path. Reminders are also silent during Smart Pause and while paused
from the menu.

## No menu bar item

Menu bar space is limited on notched Macs; apps further left of the Control Center can be hidden.
Quit other menu bar apps or widen the gap, then relaunch. A development build must run from
`~/Applications`, not from `dist/`.

## `brew upgrade` finds nothing new

The tap builds bottles after each release, which takes about 5 to 7 minutes. Run `brew update` and
try again.

## The walking pad does not connect

- The pad's phone app may hold the only connection; close it.
- Wake the pad by stepping on the belt, then check the status line in Settings › Walking Pad.
- Allow Bluetooth for Break Reminder in System Settings › Privacy & Security.

## Reset

Settings › About › Reset All Settings restores the defaults. History is kept.
