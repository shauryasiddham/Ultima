# Ultima: notes for future Claude sessions

Ultima is a native macOS menu bar app (Spotlight replacement + Dynamic Island + fan monitor +
auto-quit) for one user who does not code. You do all engineering. Explain in plain English;
only ever ask them to copy-paste a command or click something specific.

## Status
- [x] M1 Project setup + design system
- [x] M2 Command bar core
- [x] M3 Auto-update pipeline (Sparkle 2.10 + GitHub Releases + appcast, `scripts/release.sh`)
- [x] M4 Command bar complete (clipboard, snippets, windows, processes/ports, contacts, bookmarks, dictionary, custom commands)
- [ ] M5 Dynamic Island
- [ ] M6 Auto-quit
- [ ] M7 Fans (monitor first; supervised write test)
- [ ] M8 AI
- [ ] M9 Polish + profiling

## Build & test
The cloud session is Linux and cannot build macOS apps. Builds run on the user's Mac
("jarvis-m5-pro", attached via Remote Control; project at ~/Developer/Ultima). On the Mac:
- `scripts/test.sh` runs unit tests (`swift test`).
- `scripts/build.sh` builds `build/Ultima.app` (SwiftPM + assemble + codesign).
- `scripts/run.sh` builds, installs to /Applications and relaunches. `scripts/run.sh --show-command-bar` opens the panel on launch (for screenshots).
- `scripts/setup-signing.sh` ran once (by the user; the Mac blocks remote keychain access) and created
  the self-signed "Ultima Local Signing" cert. Designated requirement = identifier + cert leaf hash, stable.
- Dev launch flags (Sources/Ultima/DevHooks.swift): `--show-command-bar --query "x" --move N --show-settings
  --show-onboarding --settings-pane "Command Bar" --snapshot DIR`. Snapshots render Ultima's own windows to PNG (no Screen Recording needed;
  vibrancy doesn't render in them). The remote session cannot run `screencapture`.

### Working across the two copies
The cloud checkout is the primary copy and the only one that pushes to GitHub. In practice, edit and
build on the Mac copy, then mirror the same edits into the cloud copy and confirm both are identical with
`git ls-files -co --exclude-standard | sort | xargs shasum | shasum` on each side before committing here.
The Mac copy's local git (branch `work`) only records sync points; never push from it.
The Mac refuses remote access to `security`, ~/.ssh and saved logins: ask the user to run such steps.

## Releasing (auto-update)
`scripts/release.sh [patch|minor|major|X.Y.Z] "notes"` on the Mac: build → codesign → zip → EdDSA-sign
(`sign_update --ed-key-file`) → write dist/appcast.xml → `gh release create vX --target <branch>` with the zip
and appcast as assets. Push the branch from the cloud copy first so the tag points at matching code.
- Feed: https://github.com/shauryasiddham/Ultima/releases/latest/download/appcast.xml (always the newest release).
- Update key: ~/Developer/Ultima-signing/sparkle_private_key (base64 Ed25519 seed, made by
  scripts/make-update-key.sh). Public key is SUPublicEDKey in Support/Info.plist. Losing the private key
  means installed copies can't accept new updates. Never commit it.
- CFBundleVersion is a UTC timestamp (yyyymmddHHMM), so it always increases.
- Checks: at launch (+5 s) and every 4 h. Install is one click in Sparkle's window.
- Verified end to end on the Mac (0.1.0 build 1 → 0.2.0 via the live feed). Test again with:
  `echo 0.1.0 > VERSION && ULTIMA_BUILD_NUMBER=1 scripts/build.sh`, install, launch with `--check-updates`.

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
- `Clipboard`: ClipboardMonitor (polls changeCount every 0.5 s, skips concealed/transient types, clipboard.json).
- Command bar modes come from `QueryMode` (clip, win, ps/kill, port/ports, define, snip, @). Custom commands are
  plain-language steps parsed by `Step.parse`; snippets and commands live in snippets.json / commands.json (`ListStore`).
  Permissions are requested one at a time via `Permissions.ensure` only when a feature needs them.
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
