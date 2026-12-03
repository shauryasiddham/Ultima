# Ultima

A calm, fast command bar for macOS, with a Dynamic Island, fan monitor and auto-quit for idle apps.
Native Swift and SwiftUI. Local-first: no accounts, no tracking.

## Using it
- **⌥ Space** opens the command bar from anywhere (change it in Settings).
- Type to find apps, files, folders, System Settings panes and commands.
- Type math (`(12+8)*3`, `20% of 150`) or conversions (`10 km to mi`, `72f in c`) for instant answers. ↩ copies the result.
- **↩** open · **⌘↩** show in Finder · **⌥↩** quit app / copy path · **⌘1–9** open row 1–9 · **Esc** clear / close.
- Ultima learns what you pick for what you type. Set aliases (e.g. `c` → Chrome) in Settings › Command Bar.

## Building (on a Mac with Xcode)
```bash
scripts/test.sh     # unit tests
scripts/run.sh      # build, install to /Applications, launch
```
See `CLAUDE.md` for architecture and decisions.
