# Ultima

A calm, fast command bar for macOS, with a Dynamic Island, AI answers, a fan monitor and auto-quit for idle apps.
Native Swift and SwiftUI. Local-first: no accounts, no tracking, no API keys.

## Using it
- **⌥ Space** opens the command bar from anywhere (change it in Settings).
- Type to find apps, files, folders, System Settings panes, contacts, bookmarks and your own commands.
- Type math (`(12+8)*3`, `20% of 150`) or conversions (`10 km to mi`, `72f in c`) for instant answers. ↩ copies the result.
- **↩** open · **⌘↩** show in Finder · **⌥↩** quit app / copy path · **⌘1–9** open row 1–9 · **Esc** clear / close.
- Modes: `clip` clipboard history, `snip` snippets, `win` windows, `ps` / `kill` processes, `port 3000`, `define word`.
- `timer 5m tea` starts a countdown in the island.
- Ultima learns what you pick for what you type. Set aliases (e.g. `c` → Chrome) in Settings › Command Bar.

### AI
Type a question and press **Tab**. Or copy some text and run *Summarize Clipboard*, *Rewrite Clipboard Politely*,
*Fix Grammar in Clipboard*, *Explain Error in Clipboard* or *Translate Clipboard to English*.
Answers come from Apple Intelligence on your Mac by default. Gemini (signed in with your Google account) or Claude
(signed in with your Claude account) can be chosen in Settings › AI. Nothing is sent until you ask.

### Dynamic Island
Hover over the notch. It's where Ultima lives (there's no menu bar icon; open Ultima from Applications to get Settings,
or type "Ultima Settings" in the command bar). Three pages, switched with the tab bar under it:
- **Home:** clock, battery, music with controls, temperatures and fan modes, quick timers and shortcuts, downloads,
  your next calendar event (optional), AI answers and Ultima's own alerts.
- **Controls:** volume, display brightness and keyboard light sliders; microphone, Bluetooth, dark mode,
  keep awake, cleaning mode and an internet speed test.
- **Apps:** search, Ask AI, clipboard, a camera mirror, speed test, cleaning mode, pause Auto-Quit, updates, Settings, quit.

The volume, brightness and keyboard-light keys show an animated slider in the island instead of Apple's pop-up
(needs Accessibility). AirPods and other Bluetooth devices, the charger, low battery and USB drives get their own
animations. Look (black, gradient or Liquid Glass, colors, transparency) and open/close timing are in Settings › Island.
It hides when an app is full screen.

### Controls
- **Cleaning mode:** turns the keyboard off for a minute or two so you can wipe it; click Done in the island to finish.
- **Bluetooth off while asleep:** back on as soon as the Mac wakes.

### Fans
Temperatures and fan speed in the menu bar and Settings › Fans, and a warning when your Mac stays hot.
Changing fan speed needs a small helper installed once with an administrator password (the command is in Settings › Fans).
Ultima only ever raises fan speed within Apple's limits, and Apple's automatic control returns when Ultima quits or stops responding.

### Auto-Quit
Per-app rules: quit after N minutes with no windows, or N minutes unused. Apps are asked to quit normally
(never forced), and the app in front or one playing sound is never touched. Pause it from the island's Apps page.
**Quit on close** quits an app as soon as you close its last window (Finder, Music, Mail, Messages and others you
choose are left alone).

## Building (on a Mac with Xcode)
```bash
scripts/test.sh     # unit tests
scripts/run.sh      # build, install to /Applications, launch
```
See `CLAUDE.md` for architecture and decisions.
