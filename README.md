<p align="center">
  <img src="docs/icon.png" width="128" alt="Pomodoro Overlay icon: a tomato seen from above, ringed by a timer dial">
</p>

# Pomodoro Overlay

A floating macOS timer that keeps your current task in view, and asks why when you quit early.

<img src="docs/overlay.png" width="300" alt="The overlay showing the task 'Write the launch post' with 24:53 left, a reset button, and a Pause button">

**[Download for Mac](https://github.com/codyhxyz/pomodoro/releases/latest/download/Pomodoro-Overlay.dmg)** · macOS 14+, Apple silicon and Intel · signed and notarized by Apple

Open the disk image and drag Pomodoro Overlay into Applications. It's still early, so pardon our juice 🍅.

## What it does

- **Stays on top.** Your task and the time left float above everything, including full-screen apps. Drag it anywhere. Click the task or the time to change it.
- **Holds you to it.** There's no "Later" button. Skipping a reminder or ending a focus early means writing down why, in at least 50 characters.
- **Keeps a journal.** Every finished focus and every reason goes in the journal (⌘J), with a 7-day summary.
- **Flows into breaks.** Breaks start on their own. The next focus waits for you, ringing until you're back.
- **Fills in your calendar.** Focus sessions of 5 minutes or more can become events on any calendar your Mac knows about: iCloud, Google, or Exchange.
- **Works on stream.** Turn on "Show in OBS" in Settings, then point an OBS text source at one of the files it lists. macOS may ask you to let OBS access data from other apps.

## Principles

- Minimal, native, free, and open source.
- As few settings and design decisions as possible.
- No account, server, or tracking. The journal is a plain file on your Mac: `~/Library/Containers/xyz.codyh.PomodoroOverlay/Data/Library/Application Support/Pomodoro Overlay/journal.jsonl`.

## Build

Requires Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`). `project.yml` is the source of truth for `PomodoroOverlay.xcodeproj`.

```sh
make project   # regenerate the Xcode project after editing project.yml or adding files
make run       # build, install to ~/Applications, and launch
```

Releases are built by Xcode Cloud. See [CHANGELOG.md](CHANGELOG.md) for what's new.
