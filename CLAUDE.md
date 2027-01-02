# Ultima: notes for future Claude sessions

Ultima is a native macOS menu bar app (Spotlight replacement + Dynamic Island + fan monitor +
auto-quit) for one user who does not code. You do all engineering. Explain in plain English;
only ever ask them to copy-paste a command or click something specific.

## Status
- [x] M1 Project setup + design system
- [x] M2 Command bar core
- [x] M3 Auto-update pipeline (Sparkle 2.10 + GitHub Releases + appcast, `scripts/release.sh`)
- [x] M4 Command bar complete (clipboard, snippets, windows, processes/ports, contacts, bookmarks, dictionary, custom commands)
- [x] M5 Dynamic Island
- [x] M6 Auto-quit (verified: quits a test app politely, leaves others)
- [x] M7 Fans: monitor verified on M5. Write path built (root helper) but NOT verified until the user installs
      the helper and `--fan-test` passes; result is stored in UserDefaults `fanControlVerified`.
- [x] M8 AI (Apple on-device verified end to end; Gemini CLI installed but not signed in; Claude CLI not installed)
- [x] M9 Polish + profiling (idle ≈0.25% CPU, ~62 MB RSS with the menu bar readout on)
- [x] 1.1.0 Island redesign (rounded notch shape, dashboard, Appearance settings). Published.
- [x] 1.2.0 (published) Island pages (Home/Controls/Apps tab bar), volume/brightness/keyboard HUD via media-key tap, cleaning mode,
      Bluetooth off while asleep, device/charger/drive alerts, camera mirror, speed test, quit on close, open/close
      delays, no menu bar icon. User tested: keyboard light, cleaning, mirror work.
- [x] 1.3.0 (published) Fixed volume/brightness keys sticking (LevelStep: readbacks are slightly off-grid; SystemControls remembers
      its last level for 4 s). Device alerts for any headphones/speakers/mice (DeviceIcon, battery from
      `system_profiler -json SPBluetoothDataType` via BluetoothReport), signal-ring ToastIcon, Settings previews.
      Settings › Island: Size (notch width/height ±, open width/height; `IslandAppearance.adjusted(_:)`), pop-up
      styles (segments/bar/wings "Notch"/slim/big, colors, percent, duration), Motion (smooth/bouncy/snappy sets
      `Motion.island`). Blur-scale `islandContent` transitions. Dev flag `--hud-style` saves the style: delete
      `islandHUDStyle` afterwards.
- [x] 1.4.0 (published) Jarvis voice assistant, island Layout settings (widgets on/off, order, small/wide,
      Controls/Apps page toggles), one-click fan helper install (Settings › Fans, osascript admin prompt).
      Verified on the Mac: build, 69 tests, island snapshots, typed requests through Claude (answers and actions).
      NOT yet verified: holding the talk key + speech (needs the user to grant microphone/speech), speaking replies,
      fan helper install (user must click Install and enter their password). Also: installer moves a stray file left at
      /Library/PrivilegedHelperTools by iFan into the folder; island stays visible in full-screen apps on notched screens.
- [x] 1.5.0 (published) Island "Open animation" (Settings › Island › Timing: Morph default / Unfold / Liquid / Fade;
      `IslandAppearance.OpenStyle.current` read by `AnyTransition.islandContent`; arrivals delayed a beat, departures
      quick; `IslandController.previewOpen()`). Command bar "Island" style (default; `commandBarStyle` = island|classic):
      black `NotchCardShape` grows out of the notch (level statusBar+3), height follows content via `CardHeightKey`,
      selection glows in the island colours (`commandBarAccent` env), shrinks back on close (orderOut after 0.4 s).
- [x] 1.5.1 (published) Classic command bar is the default again (one-time reset via `commandBarStyleReset151`) and
      polished: layered glass (accent wash, top-edge highlight, soft shadow + accent glow), height measured with
      `CardHeightKey` and animated, spring open (scale/offset/blur on content only, never on the glass), accent divider,
      search icon lights up while typing, accent caret, selection in island colours (softer in light mode), rows cross-fade.
- [x] 1.5.2 (published) Volume/brightness pop-up glitching in full-screen apps (bar + percentage vanished, flicker).
      Causes found with `--hud-fullscreen-test DIR|none` (bursts of pop-ups while a test window enters/leaves full
      screen; logs main-thread stalls, occlusion and screen-parameter events, saves island frames; "none" = no frames):
      (1) macOS posts didChangeScreenParameters on every full-screen switch with nothing changed, and the controller
      rebuilt every island window: now `screensChanged()` rebuilds only if `screenLayout()` differs. (2) Animations that
      run while the island window is briefly occluded during the Space slide get stuck: on occlusion→visible, Space
      change and screen-parameter change, `redrawSoon()` bumps `model.redrawToken` (now and +0.6 s, no animation,
      skipped while open), which is `.id` on IslandView's root. Re-id'ing only HUDRow left stuck dimmed ancestors.
- [x] 1.5.3 (published) Launch freeze: on macOS 27.4 beta, `AEDeterminePermissionToAutomateTarget` (even with ask=false) never
      returned, and NowPlayingSource.start() called it on the main thread inside applicationDidFinishLaunching, so the app
      sat frozen for a day (no island, clicking the app did nothing). Diagnosed with `sample PID`. The check now runs on
      NowPlayingSource's queue, and `AppleScript.run` executes on its own serial background queue (completion on main).
      Rule: never send Apple Events, run AppleScript or wait on TCC on the main thread.
- [x] 1.6.0 (published) Crash fix: holding the Jarvis talk key crashed Ultima (AVAudioEngine installTap threw an ObjC
      exception, likely after a mic/headphone change). SpeechListener now makes a fresh AVAudioEngine per session and wraps
      tap/start/stop in `ObjCSafety.catching` (new tiny ObjC target); failures become a "microphone busy" message. Verified
      with `--mic-test` (launch via `open -n … --args --mic-test`, else TCC sees the terminal as responsible and skips).
      New commands: Pick Color (NSColorSampler → hex copied; click path NOT verified remotely), Keep Awake for 1 Hour
      (`SystemToggles.keepAwake(for:)`, verified), island confirmations via `IslandHooks.notify` (Keep Awake, Copy IP,
      Empty Trash, Hidden Files, Eject). Island page switches slide sideways (`AnyTransition.islandPage`, `model.pageForward`);
      Settings panes fade. Dev flags: `--enter` (press Return in the command bar), `--page-test DIR`, `--mic-test`;
      `--expand-island` now uses `island.open()` (pinned) so a stray pointer doesn't close it before the snapshot.
- [x] 1.7.0 (published) Battery widget on the island's Home page (`HomeWidget.battery`, on by default, wide): ring, time left/to full
      (IOPS), health = NominalChargeCapacity/DesignCapacity and cycles (AppleSmartBattery IORegistry), top 3 energy apps from
      `top -l 2 -s 1 -o power -stats pid,power,command` on a background queue at most every 20 s (helpers folded into their app;
      pure parsing in UltimaCore/Battery.swift). Memory leak fixed: `.contentTransition(.numericText)` kept ~0.7 MB per
      volume/brightness change forever (app reached 300-430 MB after days); removed from HUDRow and the sliders. Found with the
      new dev flag `--stress N --phases island,hud,hudsame,hudgap,toast,commandbar,cbshow,cbquery` (logs phys_footprint; command
      bar plateaus ~110 MB = caches, not a leak). Also off the main thread now: `shortcuts list` (cached, warmed when Jarvis
      starts listening) and Toggle Hidden Files. Still on main: Jarvis's file search (mdfind) inside Executor.run.
- [x] 1.8.0 (published) Jarvis can use any app (`use_mac`), file/message/email actions, Claude sign-in button, three logos
      (`jarvisLogo` = reactor|bars|hexagon). Verified on the Mac: Calculator and Safari tasks through Claude, folder create + rename,
      delete question (no answer = no; file kept), text question shown. NOT verified: really sending a text, writing an email,
      Esc / talk key stopping a task, the Sign In button, window pictures (Screen Recording), speech.
- [x] 3.3.0 (published) Phone link (Settings › Jarvis › Phone, `phoneLink`, off by default) for **Ultron for Android** (`android/`, Kotlin, v0.1.0; the user's phone: Oppo Reno 13 Pro 5G, Android 16).
      The Mac only relays: PhoneLink.swift (NWListener 47823, Bonjour `_ultron._tcp`, one tool-less Sonnet `ClaudeSession` per connection; AES-GCM with keys from a secret in the QR code, UltimaCore/
      LinkCrypto.swift = the app's LinkCrypto, pinned to the same test vector). All rules are in the phone app: Core.kt (Quick commands, `Safety`, prompts; `gradle testReleaseUnitTest`), Agent.kt (loop; the
      screen is only sent when needed, and `look_up` is refused once it has been), Screen.kt (accessibility tree, gestures), Overlay.kt (button + card), AskActivity (speech/typing), MainActivity (setup).
      Money always asks, even in Never ask; passwords never; its own app is off limits. Build, sign and install: `scripts/phone-build.sh [--install [SERIAL]]` on the Mac (tools in ~/Developer/android-tools,
      key in ~/Developer/Ultima-signing/ultron-android.p12: never commit or lose it).
      Verified on an Android 16 emulator through the Mac's real Claude (~1 s a step): timer, volume, open app, dark theme, Wikipedia, weather, delete alarm (no answer = kept; yes = deleted), picture, Stop, no Mac.
      NOT verified: anything on the Oppo itself, speech, scanning the code, finding the Mac over Wi-Fi, calls, texting (auto mode refuses message tests), torch, power-button start, ColorOS killing the app.
      Emulator: `sdk/emulator/emulator -avd ultron -no-window -no-audio` with ANDROID_AVD_HOME=~/Developer/android-tools/avd; `--phone-link FILE` writes the link for it. uiautomator dump switches the app's
      service off: tap by position instead. Switch the service on with its full class name.
- [x] 3.2.0 (published) Dead click areas, found with the new `--click-test FILE` (launch with `open -n -g … --args -look X --click-test FILE`; presses every button at its centre and corners, then
      slides off so nothing happens; really clicks the Settings menu, the widget list and the AI choice, and puts those back). Worst one: in every look but Original, the Settings menu sat under the
      window's title bar, so "General" and half of "Look" took no clicks; those looks now use their own two columns instead of NavigationSplitView (+ `WindowChrome`). Rules: a button drawn by its own
      label uses `BoxButtonStyle(least:)`, never `.plain`/`.borderless`, with `contentShape(Rectangle())`; a `Label` inside a Toggle needs it too (the gap between icon and name was dead).
      All clean in Fancy and Original (only the switched-off first "up"/last "down" arrows show DEAD). Also "Speak" (Settings › Jarvis › Voice; `jarvisSpeakPart` = whole|first|word,
      UltimaCore/SpokenPart.swift): how much is read aloud; everything still shows in the island. The user called the 3.1.0 voice "definitely better" but not very appealing.
      NOT click-tested: the command bar's rows, Pixelated/Terminal/Minimal (same layout as Fancy).
- [x] 3.1.0 (published) Natural voice: Kokoro (Apache 2.0), on the Mac. NaturalVoice.swift downloads it (Settings › Jarvis › Voice, or `--get-voice`; 360 MB, pinned by SHA-256) into
      Application Support/Ultima/Voice; `UltimaVoice` (Sources/UltimaVoice/main.c, in Contents/Helpers) loads the engine, ~790 MB while awake, closed 45 s after the last word, started early
      by `Speaker.getReady()`. First sound 0.4-0.8 s after the answer. Automatic for Ultron = Michael; `natural.*` voice ids. The engine must stay at sherpa-onnx 1.13.8: 2.x silently leaves out
      words that aren't in its list. It contains espeak-ng (GPL): keep it a separate download and process, never in the repo or the app. Checked by transcribing the recordings;
      NOT verified: what the user thinks of the sound.
- [x] 3.0.2 (published) Bugs from 3.0 ("buggy ever since Ultron"), found with the new `--motion-test DIR|none` (films the real island, logs stutters, types into the command
      bar). (1) IslandBackground picked a different view open and closed, so SwiftUI cross-faded instead of growing the shape: every layer must always be there and only fade.
      (2) `Group {…}.frame().clipShape()` applies to each child, so leaving pages hung below the island: use a ZStack. (3) Fancy slowed down snappy motion (`Motion.islandMayLinger`).
      (4) Speaker held up the main thread ~180 ms per answer: it runs on its own queue now and keeps the best voice. (5) The command bar lost the cursor after a look change.
      (6) The worst: RunningLight repainted an AngularGradient 24×/s on the processor (40% CPU, ~90% of the main thread with the island open). Now `ColorWheel` (CAGradientLayer turned by
      Core Animation, masked). (7) Waveform's repeatForever never stopped, even paused (~9% CPU, in every version so far): Core Animation too. Fancy is now 0.05% closed, 1.8% open.
      Rule: anything that moves forever is a CALayer animation, not TimelineView/repeatForever; measure with `ps -o time=` over 20 s, and with music paused AND playing.
- [x] 3.0.1 (published) Ultron's voice: user found 3.0.0 "way too deep and way too robotic", wants natural and understated. Now Reed (or a downloaded en-US man's voice), −70/−120 cents,
      faint metal (now only the fallback; see 3.1.0). They asked to use Marvel Rivals' Ultron recordings: declined (a real actor's voice; never clone or ship it).
- [x] 3.0.0 (published) Ultron and looks. Settings › Look: Original, Fancy, Pixelated, Terminal, Minimal (`Look.current`, key `look`) plus a colour theme
      (first preset "Ultron Red"); applies to island, command bar, pop-ups, cards and Settings. `Persona` jarvis|ultron (`assistantPersona`, Ultron by default, switched on once
      via `ultronIntroduced`; each one's colours, logo and voice are kept under `personaStyle.<id>` by `PersonaSwitch`) and `UltronManner` cold|villain. Verified on the Mac: 99 tests,
      pictures of the looks, replies in both manners, ~2% CPU with the island open in every look, silent playback and interrupting of the voice.
      VOICE: macOS lists Siri voices (`com.apple.siri.*`) that apps can't use and silently speaks with Daniel (British) instead: never pick them. Ultron = en-US male natural voice if
      downloaded, else Eloquence Reed, rendered with `write` and played through `MachineVoice` (pitch, EQ, 9 ms echo). Effects need 44.1 kHz, so a mixer converts first.
      NOT verified: how the voice sounds to a person, Evan/Nathan (not installed), clicking between Jarvis and Ultron by hand.
- [x] 2.1.0 (published) Faster Jarvis, measured on the Mac (planning step, median of 6): 2.81 s → 1.35 s. ~1 s of the old wait was the one-shot `claude -p`
      taking that long to EXIT after answering (now a `ClaudeSession`, read until "result", then closed); ~0.4 s is `Brain.getReady()`
      starting Claude when the talk key is held or the text box opens (230 MB, let go after 120 s, on cancel, or when an instant command didn't need it).
      So `Brain.instructions` must stay the same for every request; anything about the moment goes in `Brain.situation`. Sonnet is the default (once, `jarvisSonnet210`).
      Instant weather (Open-Meteo, no key; `jarvisCity`, else the clock's city) and sums/units (`SpokenMath`), in UltimaCore/Quick.swift.
      NOT verified: early start through the real talk key (tested with `--assistant "…" --ready`). Never test with requests that could message people:
      the user may have set Never ask. Proposed next: a plan that can use one action's result for the next, direct Mail/Calendar control, Terminal last.
- [x] 2.0.0 (published) Jarvis abilities: cards (diagrams, charts, tables, timelines, mind maps, maths, quizzes, 3D), web answers,
      reading the screen/an area/documents, writing Word/PDF/text/CSV/web pages, editing files with a diff + Undo, rewriting selected
      text, "show me how" rings, reminders and routines, My Apps (`jarvisApps`; user's: notes=Folio, browser=Prime), taught how-tos,
      Asking First (`jarvisAsk` = never|risky|always). Verified on the Mac: flowchart, web chart, quiz + 3D, Word write + edit, PDF write
      + read, screen question, selected text, reminder, routine, first ring step, Always/Never ask, "open my notes" → Folio.
      NOT verified: dragging over an area, clicking through a whole "show me how", the card's Undo/Save/Done buttons by hand, a note
      written into Folio step by step, buying/sending with Never ask. Left out on purpose (told the user): MCP connections, skills from links,
      hands-free conversation, photos in cards, animated characters, paid voices, running Terminal commands directly.
- [x] 1.9.0 (published) Better dictation (Assistant/Dictation.swift): SpeechAnalyzer on macOS 26+ with two modules at once,
      DictationTranscriber (takes names via AnalysisContext, drops words it's unsure of) and SpeechTranscriber (keeps them);
      `DictationText.choose` merges, and Claude gets both readings plus the installed app names. Always en_US for English:
      the user's Mac is en_SG, whose model is much worse (24 noisy recordings: 7% vs 2% of words wrong). Mic opens at ~0.1 s
      into the hold, keeps listening 0.35 s after release; Mac mic instead of a Bluetooth one. Text box for Jarvis: double-tap
      the talk key, click the Jarvis widget, or "Type to Jarvis" (phase `.typing`; IslandPanel can be key only then, and gets
      rid of the keyboard with orderOut + orderFront). Verified: recordings through the app (`--dictation-test DIR` of .caf), text
      box focus/hand-back/answer (`--type-test TEXT`), mic start. NOT verified: the user's real voice, the double tap, Esc and
      paste in the box, Bluetooth mic switch. Don't test through the speakers and mic: it records people in the room.
      Test launches don't write Jarvis's memory.
- [x] 1.4.2 (published) Island panel level = statusBar + 2: macOS 26's MenuBarAgent is also at layer 25 and ordered in
      front, so in full-screen apps the sliding menu bar hid the island (found with `--fullscreen-test`, which toggles a
      test window in/out of full screen and logs `IslandController.debugState()`: windows above the island, occlusion).
- [x] 1.4.1 (published) "Stay open within" slider (Settings › Island, `islandHoverReach`, default 24 pt): how far the
      pointer may stray outside the open island. Switching pages keeps the pre-switch hover area (`stickyArea`) until the
      pointer leaves, so a tab click never closes the island when the page shrinks.

## Build & test
The cloud session is Linux and cannot build macOS apps. Builds run on the user's Mac
("jarvis-m5-pro", attached via Remote Control; project at ~/Developer/Ultima). On the Mac:
- `scripts/test.sh` runs unit tests (`swift test`).
- `scripts/build.sh` builds `build/Ultima.app` (SwiftPM + assemble + codesign).
- `scripts/run.sh` builds, installs to /Applications and relaunches. `scripts/run.sh --show-command-bar` opens the panel on launch (for screenshots).
- `scripts/setup-signing.sh` ran once (by the user; the Mac blocks remote keychain access) and created
  the self-signed "Ultima Local Signing" cert. Designated requirement = identifier + cert leaf hash, stable.
- Dev launch flags (Sources/Ultima/DevHooks.swift): `--show-command-bar --query "x" --move N --show-settings
  --show-onboarding --onboarding-step N --settings-pane "Command Bar" --island-demo --expand-island --ask "q" --wait N
  --fan-test --screen-test FILE|read --autoquit-test BUNDLE_ID --island-page home|controls|apps|camera --hud volume|brightness|keyboard|mic
  --device-demo --cleaning-demo --fullscreen-test --hud-fullscreen-test DIR|none --assistant "request" --spoken --dictation-test DIR --type-test TEXT --assistant-demo typing|listening|thinking|answer|confirm --enter --page-test DIR --mic-test --voice-test FILE.caf --motion-test DIR|none --get-voice --click-test FILE --phone-link FILE --snapshot DIR --real`.
  `--real` saves windows as the screen shows them; lay them over grey with ffmpeg before judging glows (see-through pixels look solid otherwise). Try a look without saving it: `-look pixel`.
  `--assistant` really runs the request (use harmless ones). `--cleaning-demo` only draws the banner; it never blocks the keyboard. Any dev flag skips onboarding and the Downloads watcher (no prompts). Snapshots render Ultima's own windows to PNG (no Screen Recording needed;
  vibrancy doesn't render in them). The remote session cannot run `screencapture`.

### Working across the two copies
The cloud checkout is the primary copy and the only one that pushes to GitHub. In practice, edit and
build on the Mac copy, then mirror the same edits into the cloud copy and confirm both are identical with
`git ls-files -co --exclude-standard | sort | xargs shasum | shasum` on each side before committing here.
Quick sync cloud → Mac: push the dev branch, then on the Mac
`git fetch https://github.com/shauryasiddham/Ultima.git BRANCH && git checkout FETCH_HEAD -- .` (doesn't remove deleted files).
The Mac copy's local git (branch `work`) only records sync points; never push from it.
The Mac refuses remote access to `security`, ~/.ssh and saved logins: ask the user to run such steps.

## Releasing (auto-update)
**Standing permission from the user:** after fixing something they asked for, publish the update yourself
(build, test, sync, push, `scripts/release.sh`) without asking "should I publish?". Still verify before releasing.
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
  Every view uses these and never hard-codes values. Looks: write `Pill()`, `Dot()`, `Box(radius)`, `Glyph("symbol")`, `.uiFont(size, weight)`, `Color.ink`, `Color.neon`
  instead of Capsule/Circle/RoundedRectangle/Image(systemName:)/.font(.system)/.white, or the view won't follow the chosen look (Look.swift, Surfaces.swift).
  Pixel font: Support/PixelFont.ttf (Jersey 10, OFL licence next to it).
- `SystemKit`: HotKey (Carbon RegisterEventHotKey, no permissions), KeyCombo, SystemActions, AppleScript, Shell, IconCache, AppPaths.
- `CommandBar`: non-activating NSPanel + SwiftUI. SearchEngine ranks in-memory sources synchronously
  per keystroke; Spotlight file results (NSMetadataQuery, debounced 60 ms) merge in afterwards while
  keeping the selected item. Keys are handled by a local NSEvent monitor (arrows, ↩ ⌘↩ ⌥↩, ⌘1–9, ⌃N/⌃P, Esc, ⌘,).
  Tab asks AI about the typed text.
- `Clipboard`: ClipboardMonitor (polls changeCount every 0.5 s, skips concealed/transient types, clipboard.json).
- Command bar modes come from `QueryMode` (clip, win, ps/kill, port/ports, define, snip, @). Custom commands are
  plain-language steps parsed by `Step.parse`; snippets and commands live in snippets.json / commands.json (`ListStore`).
  Permissions are requested one at a time via `Permissions.ensure` only when a feature needs them.
- `Island`: IslandController (one non-activating .statusBar panel per notched display, hover via global mouseMoved
  monitor; shows in full-screen apps on notched screens unless `islandOverFullScreen` is off, hides there on others), IslandModel (timers, toasts, activities, now playing,
  next event, AI answer; `compact` decides what wins), NowPlayingSource (Music/Spotify distributed notifications +
  AppleScript), CalendarSource (EventKit, opt-in), DownloadsSource (DispatchSource on ~/Downloads; open() runs off the
  main thread because it blocks on the TCC prompt).
- `AI`: AIService with providers apple (FoundationModels, weak-linked), gemini (`gemini -p … -o text`,
  env GOOGLE_GENAI_USE_GCA=true; ready when ~/.gemini/oauth_creds.json exists), claude (`claude -p … --permission-mode plan`).
  CLIs run in the empty "Application Support/Ultima/AI Workspace" folder. Tab in the command bar asks; Esc returns.
- `AutoQuit`: AutoQuitManager (autoquit.json rules, 30 s check, CGWindowList window counts, CoreAudio per-process
  output to skip apps playing sound, polite `terminate()` only). Pure policy in UltimaCore/FeatureLogic.swift.
- `Sensors`: SMC reader (raw IOKit struct), HardwareSensors (fans + Tp*/Te* CPU, Tg* GPU temps). On M5: FNum=1,
  F0Mn 2317 / F0Mx 6550, mode key is lowercase `F0md` (no F0Md, no Ftst). Shared with the helper.
- `Fans`: FanController (poll 3 s when visible/active else 10 s, profiles via FanPolicy, heat alerts, menu bar readout).
- `UltimaFanHelper`: root LaunchDaemon (io.github.shauryasiddham.ultima.fanhelper) at /Library/PrivilegedHelperTools,
  socket /var/run/io.github.shauryasiddham.ultima.fans.sock; commands ping/status/auto/`set FAN RPM` (clamped to
  [Mn, Mx]); restores automatic on start, on signals, and 20 s after the last heartbeat; accepts only the console
  user's uid or root. Installed by `sudo …/Ultima.app/Contents/Resources/install-fan-helper.sh` (`--uninstall`),
  which verifies the helper's signature (identifier + cert leaf hash) first.
- `SystemKit` also has SoundControl (CoreAudio volume/mute/mic + change listener), DisplayBrightness (private
  DisplayServices via dlsym), KeyboardBacklight (private CoreBrightness KeyboardBrightnessClient, every selector checked
  with responds(to:)), MediaKeyTap (CGEventTap on NX_SYSDEFINED only; swallows handled keys) and KeyboardBlocker
  (cleaning mode; tap on key events, only while active).
- `Island` also has SystemControls (sliders/toggles state, speed test via /usr/bin/networkQuality -c, cleaning mode,
  Bluetooth off on willSleep / on at didWake with a crash-safe UserDefaults flag), DeviceSource (IOBluetooth connect/
  disconnect notifications, battery via undocumented batteryPercent* keys guarded by responds(to:), IOPS power
  notifications, NSWorkspace mounts) and IslandPages (HUDRow, CleaningRow, IslandTabBar, Controls/Apps/Camera pages).
  The open island's hover area includes the tab bar under it. `IslandController.open()` pins it open (command bar).
- `AutoQuit/QuitOnClose`: AXObserver per regular app (window created → watch its destroyed event); 0.9 s after the
  last window closes, double-checks CG + AX window counts and audio, then `terminate()`. Exceptions in UserDefaults.
- `Assistant` (Jarvis): TalkKey (flagsChanged monitors; hold ≥0.22 s, double tap types, any other key cancels), SpeechListener
  (microphone, AVAudioEngine level) feeding a `Dictation` (modern or classic SFSpeechRecognizer), Speaker (AVSpeechSynthesizer), AssistantMemory
  (assistant-memory.json: facts + turns, last 15 min sent as context), Brain (`claude -p --model haiku|sonnet
  --json-schema … --tools "" --strict-mcp-config --setting-sources "" --no-session-persistence` in the AI Workspace
  folder, ~4 s; Apple FoundationModels fallback for answers), Executor (runs only `ActionCatalog` actions; never
  scripts; skips "Photos Taken"), Assistant (coordinator). Pure parts in UltimaCore/Assistant.swift: QuickIntent
  (instant local commands; anything with "and/then/except" goes to Claude), ActionCatalog (risky ones confirm),
  AssistantPlan decoding, WidgetLayout. Command bar Tab sends typed text to Jarvis when it's on.
- `Assistant` using apps: ScreenAgent (loop: read screen → Claude replies with JSON steps → do them; max 30 rounds, Esc stops),
  ScreenReader (AX list of the front app; `readAll` for whole pages; picture only when asked), ScreenHands (tagged synthetic
  events), ClaudeCLI (`ClaudeSession` = one stream-json process per task, always Sonnet: Haiku misclicked; `ClaudeAccount` =
  sign-in state; API-key env vars are stripped), FileWork, Messaging. Rules live in code, not the prompt: UltimaCore/ScreenControl.swift
  `ScreenSafety` (go/ask/never), `FileRules`. Steps carry id + label; a mismatch trusts the label. Every question goes
  through `Assistant.ask`; silence counts as no. `--assistant` logs each step to stderr.
- `Assistant` making things: Studio (look_up, show_visual, read_*, edit_*, write_file: one tool-less Sonnet `ClaudeSession` per job; WebSearch/
  WebFetch only when nothing from the screen or files is in the request: keep it that way), Cards (WKWebView panel, `Support/card.html`:
  strict CSP with a nonce, no network; test it with Playwright), Documents (read/change/make files), Guide (show_me; RingPanel is click-through),
  Reminders (reminders.json, 5 s timer; routines run through `handle(routine:)` and only `fineAlone` actions). Pure parts in
  UltimaCore/Abilities.swift. AskMode: `always` = one question per plan, `never` answers yes inside `Assistant.ask`'s callers; ScreenSafety's "never" list
  still applies. Dev flags: `--card-test FILE --card-picture FILE --reminder-test TEXT --ring-test --tall`; `-jarvisSpeak NO -jarvisAsk always`.
- `Ultima` (app): AppDelegate wiring (no status item since 1.2; reopening the app shows Settings; Ultima's own actions
  are AppCommands in the command bar), Preferences, Settings window (ten panes: General, Look, Command Bar, Island,
  Controls, Jarvis, Fans, Auto-Quit, AI, Updates; FeaturePanes.swift, ControlsPane.swift), Onboarding (four steps).

Data lives in `~/Library/Application Support/Ultima/` (usage.json, clipboard.json, snippets.json, commands.json,
autoquit.json). The app icon is drawn by scripts/make-icon.swift at build time (no binary art in the repo). Prefs in UserDefaults.

## Decisions (and why)
- **No paid Apple Developer account.** Sign with a stable self-signed cert so TCC permissions survive
  Sparkle updates (ad-hoc signatures change every build and reset permissions). The user approves the
  first launch once via System Settings › Privacy & Security › Open Anyway.
- **Repo is public** (fine with the user), which Sparkle needs for release downloads.
- **AI without API keys** (user's choice). Plan: (1) Apple's on-device Foundation Models (macOS 26+,
  free, private) as the default; (2) Gemini via Google's Antigravity CLI (`agy -p`, successor to Gemini CLI
  for personal accounts since June 2026) signed in with the user's Google AI Pro subscription;
  (3) optional Claude via the Claude Code CLI (`claude -p`) using their Claude login.
  Implemented with the `gemini` CLI (0.71 via Homebrew), but Google now refuses its sign-in for personal accounts
  ("migrate to Antigravity"); the user chose to focus on Claude. Jarvis uses only Claude + Apple.
  If Google moves personal accounts off `gemini`, add `agy` as another CLI provider in AIService.
  Local open-weight models were rejected: 5–8 GB RAM on a 16 GB machine conflicts with "light".
- **No currency conversion** (user doesn't want it; it would also add a network call).
- **Notifications from other apps can't be read** on modern macOS; the island shows Ultima's own events.
- **Now playing**: MediaRemote is locked since macOS 15.4. Use AppleScript for Music/Spotify; consider
  the perl-hosted MediaRemote workaround for others (fragile, write original code).
- **Fans**: writes are unconfirmed on M5 (vendor claims only). Build read-only monitor + "act on heat" first,
  then a supervised write test with hard min/max clamps and a watchdog that restores automatic mode.
  Base 14" M5 has one fan. Without a Developer ID, the privileged helper installs via a one-time sudo command.
- Not affiliated with or derived from Vorssaint (GPL). Never copy its code/assets.
