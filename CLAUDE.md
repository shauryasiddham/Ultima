# Ultima: notes for future Claude sessions

Ultima is a native macOS menu bar app (Spotlight replacement + Dynamic Island + fan monitor +
auto-quit) for one user who does not code. You do all engineering. Explain in plain English;
only ever ask them to copy-paste a command or click something specific.

## Status
- [x] M1 Project setup + design system
- [~] M2 Command bar core (written; first compile/run on the Mac pending)
- [ ] M3 Auto-update pipeline (Sparkle + GitHub Releases + appcast, `release.sh`)
- [ ] M4 Command bar complete (clipboard, snippets, windows, processes/ports, contacts, bookmarks, dictionary, custom commands)
- [ ] M5 Dynamic Island
- [ ] M6 Auto-quit
- [ ] M7 Fans (monitor first; supervised write test)
- [ ] M8 AI
- [ ] M9 Polish + profiling

## Build & test
The cloud session is Linux and cannot build macOS apps. Builds run on the user's Mac
(attached via Remote Control). On the Mac:
- `scripts/test.sh` runs unit tests (`swift test`).
- `scripts/build.sh` builds `build/Ultima.app` (SwiftPM + assemble + codesign).
- `scripts/run.sh` builds, installs to /Applications and relaunches. `scripts/run.sh --show-command-bar` opens the panel on launch (for screenshots).
- `scripts/setup-signing.sh` runs once and creates the self-signed "Ultima Local Signing" cert.

No .xcodeproj: Package.swift is the project. Don't add SwiftPM *resources* to targets
(Bundle.module looks in the wrong place inside a hand-assembled .app); embed assets via build.sh.

## Architecture (one module per feature)
- `UltimaCore`: pure logic, no AppKit, fully unit-tested. FuzzyMatcher (tiered: exact > prefix >
  word-prefix > initials > substring > subsequence), UsageData (frecency + per-query affinity + aliases),
  Ranker (weights in `Ranker.Weight`), Calculator (Pratt parser), UnitConverter, NumberDisplay.
- `DesignSystem`: tokens (Space, Radius, Typography, Palette, Elevation, Motion, Haptics) and
  components (GlassBackground, panelSurface, Keycap, ShortcutHint, SectionHeader, SymbolTile, button styles).
  Every view uses these and never hard-codes values.
- `SystemKit`: HotKey (Carbon RegisterEventHotKey, no permissions), KeyCombo, SystemActions, AppleScript, Shell, IconCache, AppPaths.
- `CommandBar`: non-activating NSPanel + SwiftUI. SearchEngine ranks in-memory sources synchronously
  per keystroke; Spotlight file results (NSMetadataQuery, debounced 60 ms) merge in afterwards while
  keeping the selected item. Keys are handled by a local NSEvent monitor (arrows, ↩ ⌘↩ ⌥↩, ⌘1–9, ⌃N/⌃P, Esc, ⌘,).
  Tab is reserved for "Ask AI".
- `Ultima` (app): AppDelegate wiring, status item, Preferences, Settings window (panes appear only once
  their feature ships), Onboarding.

Data lives in `~/Library/Application Support/Ultima/` (usage.json). Prefs in UserDefaults.

## Decisions (and why)
- **No paid Apple Developer account.** Sign with a stable self-signed cert so TCC permissions survive
  Sparkle updates (ad-hoc signatures change every build and reset permissions). The user approves the
  first launch once via System Settings › Privacy & Security › Open Anyway.
- **Repo is public** (fine with the user), which Sparkle needs for release downloads.
- **AI without API keys** (user's choice). Plan: (1) Apple's on-device Foundation Models (macOS 26+,
  free, private) as the default; (2) Gemini via Google's Antigravity CLI (`agy -p`, successor to Gemini CLI
  for personal accounts since June 2026) signed in with the user's Google AI Pro subscription;
  (3) optional Claude via the Claude Code CLI (`claude -p`) using their Claude login.
  Verify flags/behaviour on the Mac before relying on them; third-party sources disagreed.
  Local open-weight models were rejected: 5–8 GB RAM on a 16 GB machine conflicts with "light".
- **No currency conversion** (user doesn't want it; it would also add a network call).
- **Notifications from other apps can't be read** on modern macOS; the island shows Ultima's own events.
- **Now playing**: MediaRemote is locked since macOS 15.4. Use AppleScript for Music/Spotify; consider
  the perl-hosted MediaRemote workaround for others (fragile, write original code).
- **Fans**: writes are unconfirmed on M5 (vendor claims only). Build read-only monitor + "act on heat" first,
  then a supervised write test with hard min/max clamps and a watchdog that restores automatic mode.
  Base 14" M5 has one fan. Without a Developer ID, the privileged helper installs via a one-time sudo command.
- Not affiliated with or derived from Vorssaint (GPL). Never copy its code/assets.
