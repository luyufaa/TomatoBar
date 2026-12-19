<p align="center">
<img src="TomatoBar/Assets.xcassets/AppIcon.appiconset/icon_128x128%402x.png" width="128" height="128"/>
</p>

<h1 align="center">TomatoBar</h1>

<p align="center">
A modernized macOS menu bar Pomodoro timer forked from <a href="https://github.com/ivoronin/TomatoBar">ivoronin/TomatoBar</a>, extended with SwiftUI desktop &amp; Control Center widgets, 20-20-20 eye-rest breaks, focus statistics &amp; heatmap, full-screen app whitelisting, and Shortcuts / Emacs Org-mode hooks.
</p>

## Overview

Have you ever heard of the Pomodoro Technique? It’s a time-management method that breaks work into focused intervals separated by short and long breaks. Read more on <a href="https://en.wikipedia.org/wiki/Pomodoro_Technique">Wikipedia</a>.

TomatoBar lives quietly in your macOS menu bar with configurable work and rest intervals, optional ticking/windup/ding sounds, actionable notifications, global hotkey, and a minimal menu bar footprint.

---

## What’s New Compared to Upstream TomatoBar

| Area | Original TomatoBar | This Fork |
| :--- | :--- | :--- |
| **UI & Controls** | Classic popover with plain `Stepper` controls | Modernized card-based UI with animated icon tab bar (`Timer`, `Habits`, `Hooks`, `Stats`, `More`), compact Start/Stop/Skip header, clickable speaker mute toggles with volume %, and **direct numeric keyboard input** for all durations &amp; counts |
| **Widgets &amp; Control Center** | None | Native **SwiftUI WidgetKit Desktop &amp; Notification Center Widgets** (Small, Medium, Large) with live ticking countdowns, interactive `AppIntents` buttons (macOS 14+), and **Control Center / Menu Bar `ControlWidget`s** (macOS 26+) |
| **Eye Rest (20-20-20)** | None | Built-in **Short &amp; Long Eye Break cycle** with a calm multi-display full-screen translucent blur overlay, breathing countdown ring, live duration adjustments, Postpone, and `Esc` to skip |
| **Full-Screen Whitelist** | None | Automatically pauses eye-rest overlays and break notifications when whitelisted apps are in full-screen mode (no Accessibility or Screen Recording permission required) |
| **Focus Stats &amp; Heatmap** | Event log only | Local session history (`focus-sessions.json`), compact 16-week heatmap in the popover, and a standalone **Focus Statistics** window (`16W / 26W / 52W` hoverable heatmap, Today / 7-Day / Streak / All-Time KPIs, and recent sessions list) |
| **Focus &amp; Emacs Hooks** | None | Automatic **macOS Focus Mode** toggling via Shortcuts and **Emacs Org-Mode** clocking via `emacsclient` (`org-clock-in` / `org-clock-out`) |
| **Timer Engine** | Fixed repeating timer | Adaptive wall-clock `SessionCoordinator` (0 wakeups/sec while idle, sleep/wake &amp; clock-change reconciliation, and clean focus restoration on dismiss) |
| **URL Automation** | `tomatobar://startStop` | `startstop`, `start`, `stop`, `skipbreak`, `eyerest[/short|/long]`, and `stats` (with click-to-copy chips in **More**) |

### Feature Details

#### 1. SwiftUI Desktop Widgets &amp; Control Center Controls (`TomatoBarWidgets`)
- **Small, Medium, and Large Desktop / Notification Center Widgets**:
  - Live-ticking Pomodoro countdown (`Text(timerInterval:countsDown:)`) and progress indicators with zero polling overhead.
  - Interactive **Start / Stop**, **Skip Break**, **Eye Rest**, and **Open Stats** buttons via `AppIntents` (macOS 14+, with URL-scheme fallback on macOS 13).
  - Today’s focus time, completed session count, streak, next eye-rest status, and a 16-week focus contribution heatmap in the Large widget.
- **macOS 26+ Control Center &amp; Menu Bar Controls**:
  - **Pomodoro Timer** live toggle (`ControlWidgetToggle`) to start/stop focus directly from Control Center.
  - **Eye Rest Break** button (`ControlWidgetButton`) to trigger an immediate eye break.
- **Automatic Sync**: The host app pushes state snapshots to `~/Library/Application Support/TomatoBar/widget-snapshot.json` and coordinates widget actions via Darwin notifications.

#### 2. 20-20-20 Eye Rest Reminders &amp; Calm Multi-Display Overlay
- Configurable reminder interval (1–180 min), **Short Eye Break** duration (10–300s, presets `20s / 30s / 60s`), **Long Eye Break** duration (1–30 min, presets `3m / 5m / 10m`), and intervals per set.
- Full-screen dark frosted overlay across all displays with a breathing progress ring, live duration adjustments (`-10s/+10s`, `-1m/+1m`, preset chips), **Postpone**, and **Skip (`Esc`)**.
- **Pomodoro-aware**: Automatically pauses during Pomodoro breaks and defers during the final 2 minutes of a focus session so it never interrupts you right before finishing.
- Properly restores keyboard focus to your previously active application when dismissed.

#### 3. Full-Screen App Whitelist
- Add any `.app` bundle or pick from currently running apps in **Habits → Full-Screen Whitelist**.
- Automatically suppresses eye-rest overlays and break notifications whenever a whitelisted app is in full-screen mode, using CoreGraphics window inspection (with an optional Accessibility check if already trusted).

#### 4. Focus Statistics &amp; Activity Heatmap
- Records completed and stopped Pomodoro sessions locally to `~/Library/Application Support/TomatoBar/focus-sessions.json` (including linked Org Task IDs when Emacs clocking is enabled).
- **Compact Stats Tab**: Today, 7-Day, and Streak cards plus a 16-week GitHub-style contribution heatmap inside the menu bar popover.
- **Full Statistics Window**: Resizable modern dashboard with `16W / 26W / 52W` interactive heatmap hover tooltips, Today / Last 7 Days / Current Streak / All-Time cards, recent sessions list, and **Reveal JSON**.

#### 5. Workflow Integrations (**Hooks** Tab)
- **macOS Focus Mode (Shortcuts)**: Runs configurable Shortcuts (`Start Focus` / `Stop Focus`) when entering and exiting a focus session, with built-in **Test Start / Test Stop** actions.
- **Emacs Org-Mode Clocking**: Runs `org-clock-in` (targeting an optional Org Task ID or falling back to `org-clock-in-last`) and `org-clock-out` via `emacsclient`, with a configurable binary path and **Ping Daemon** health check.

#### 6. Modernized Popover &amp; Direct Numeric Input
- Compact header row with Start/Stop (and Skip Break during breaks) plus quick Stats access.
- Click directly into any interval pill (**Work**, **Short Rest**, **Long Rest**, **Intervals in Set**, and **Eye Rest** durations) to type exact numbers, or adjust with `-` / `+`.
- Click any sound’s speaker icon to mute/unmute, or double-click a volume slider to reset to `100%`.

---

## Requirements &amp; Build

- **macOS 13.0+** (macOS 14.0+ for interactive desktop widget buttons; macOS 26.0+ for Control Center widgets)
- **Xcode 15+** (Xcode 26+ to build the macOS 26 Control Center widgets)

> **Note on Sandboxing:** Unlike upstream TomatoBar, the main `TomatoBar.app` target runs without App Sandbox (`com.apple.security.app-sandbox = false`) so it can execute macOS Shortcuts and `emacsclient`. The embedded `TomatoBarWidgets.appex` extension runs sandboxed.

Build and install locally from source:
```bash
xcodebuild -project TomatoBar.xcodeproj -scheme TomatoBar -configuration Release -derivedDataPath /tmp/TomatoBarBuild build
rm -rf /Applications/TomatoBar.app
ditto /tmp/TomatoBarBuild/Build/Products/Release/TomatoBar.app /Applications/TomatoBar.app
open /Applications/TomatoBar.app
rm -rf /tmp/TomatoBarBuild
```

After launching `/Applications/TomatoBar.app` once, macOS registers the embedded widget extension:
- **Desktop Widgets**: Right-click your Desktop → **Edit Widgets** → search **TomatoBar**.
- **Control Center (macOS 26+)**: Open Control Center → **Edit Controls** → search **TomatoBar**.

---

## Integration with Other Tools

### Local Data &amp; Event Log
- **Focus Sessions**: `~/Library/Application Support/TomatoBar/focus-sessions.json`
- **Widget Snapshot**: `~/Library/Application Support/TomatoBar/widget-snapshot.json`
- **Event Log**: `~/Library/Caches/TomatoBar.log` (JSON state transitions; sandboxed upstream builds use `~/Library/Containers/com.github.ivoronin.TomatoBar/Data/Library/Caches/TomatoBar.log`)

### URL Scheme Commands
Control TomatoBar from scripts, Raycast, Alfred, or the terminal using `open`:

| Command | Action |
| :--- | :--- |
| `tomatobar://startstop` | Toggle timer (start focus if idle, stop if running) |
| `tomatobar://start` | Start a focus session if idle |
| `tomatobar://stop` | Stop the active session if running |
| `tomatobar://skipbreak` | Skip the current Pomodoro break and begin focus |
| `tomatobar://eyerest` | Trigger the next scheduled eye rest (short or long) |
| `tomatobar://eyerest/short` | Trigger a short eye rest overlay immediately |
| `tomatobar://eyerest/long` | Trigger a long eye rest overlay immediately |
| `tomatobar://stats` | Open the Focus Statistics window |

---

## Credits &amp; Licenses
- Forked from [ivoronin/TomatoBar](https://github.com/ivoronin/TomatoBar) (Apache-2.0 License).
- Timer sounds are licensed from buddhabeats.
