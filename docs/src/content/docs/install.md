---
title: Install
description: Install Break Reminder with Homebrew and set it up on first launch.
---

Requires macOS 13 or newer.

## Homebrew

```sh
brew install vasylherman/tap/break-reminder
open "$(brew --prefix)/opt/break-reminder/BreakReminder.app"
```

Homebrew installs a prebuilt bottle when one exists for your Mac, otherwise it builds the app
from source, so no notarization or Gatekeeper override is needed.

To start it at login use the toggle in Settings › General, or `brew services start break-reminder`.
The service also restarts the app after a crash (not after a normal Quit).

## Updates

Once a day the app checks the latest GitHub release. With a Homebrew install it upgrades itself
through `brew upgrade` at the next rest and restarts in the same state. The menu shows
"Update to x.y.z…" to do it right away. Both are toggles in Settings › General.

## First launch

The only prompt is the standard notification permission dialog. If you enable the walking pad,
macOS also asks for Bluetooth access.

## Build from source

```sh
./build.sh run       # build, assemble dist/BreakReminder.app and launch it
./build.sh install   # copy the bundle to /Applications and launch from there
```

Use `install` if you want "Launch at Login" to work: macOS registers login items by location.
