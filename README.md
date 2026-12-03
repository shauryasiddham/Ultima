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
Hover over the notch. It shows what's playing in Music or Spotify (with controls), timers, downloads, your next
calendar event (optional), AI answers you send to it, and Ultima's own alerts. It hides when an app is full screen.

### Fans
Temperatures and fan speed in the menu bar and Settings › Fans, and a warning when your Mac stays hot.
Changing fan speed needs a small helper installed once with an administrator password (the command is in Settings › Fans).
Ultima only ever raises fan speed within Apple's limits, and Apple's automatic control returns when Ultima quits or stops responding.

### Auto-Quit
Per-app rules: quit after N minutes with no windows, or N minutes unused. Apps are asked to quit normally
(never forced), and the app in front or one playing sound is never touched. Pause it from the menu bar.

## Building (on a Mac with Xcode)
```bash
scripts/test.sh     # unit tests
scripts/run.sh      # build, install to /Applications, launch
```
See `CLAUDE.md` for architecture and decisions.
