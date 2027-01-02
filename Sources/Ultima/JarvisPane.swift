import SwiftUI
import ApplicationServices
import DesignSystem
import Assistant
import UltimaCore
import Island

/// Settings › Jarvis: talk key, voice, brain, permissions and memory.
struct JarvisPane: View {
    @ObservedObject var jarvis: Assistant
    @ObservedObject var memory: AssistantMemory
    @ObservedObject var claude: ClaudeAccount
    @ObservedObject var reminders: Reminders
    @ObservedObject var appearance: IslandAppearance
    let applyAccessibility: () -> Void
    let requestAccessibility: () -> Void
    @State private var voices: [(id: String, name: String)] = []
    @ObservedObject private var natural = NaturalVoice.shared
    @State private var languages: [(id: String, name: String)] = []
    @State private var micOK = false
    @State private var axOK = false
    @State private var screenOK = false
    @State private var confirmClear = false
    @State private var apps: [String] = []
    @AppStorage("jarvisCity") private var city = ""

    init(jarvis: Assistant, appearance: IslandAppearance, applyAccessibility: @escaping () -> Void, requestAccessibility: @escaping () -> Void) {
        self.jarvis = jarvis
        memory = jarvis.memory
        claude = jarvis.claude
        reminders = jarvis.reminders
        self.appearance = appearance
        self.applyAccessibility = applyAccessibility
        self.requestAccessibility = requestAccessibility
    }

    var body: some View {
        Form {
            Section {
                PersonaPicker(jarvis: jarvis, appearance: appearance)
                    .listRowInsets(EdgeInsets(top: Space.s, leading: Space.s, bottom: Space.s, trailing: Space.s))
                if jarvis.persona == .ultron {
                    Picker("Personality", selection: $jarvis.manner) {
                        ForEach(UltronManner.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
            } header: {
                Text("Who's There")
            } footer: {
                FormNote("This changes the name, colors, logo, voice and way of talking. What he can do, and when he asks first, stays the same. He answers to both names.")
            }

            Section {
                Toggle("\(Persona.current.name)", isOn: $jarvis.enabled)
                    .onChange(of: jarvis.enabled) { _, _ in applyAccessibility() }
                Picker("Talk key", selection: $jarvis.talkKey) {
                    ForEach(TalkKey.Key.allCases) { Text($0.title).tag($0) }
                }
                .onChange(of: jarvis.talkKey) { _, _ in applyAccessibility() }
                .disabled(!jarvis.enabled)
            } footer: {
                FormNote(jarvis.talkKey == .off
                    ? "Click the microphone in the island, run “Talk to \(Persona.current.name)” in the command bar, or click the text box there to type instead."
                    : "Hold \(jarvis.talkKey.short), speak, and let go. A quick tap does nothing, so the key still works normally. Tap it twice quickly to type instead: Return sends, Esc closes.")
            }

            Section {
                Picker("Before doing something", selection: $jarvis.askMode) {
                    ForEach(AskMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            } header: {
                Text("Asking First")
            } footer: {
                FormNote(askNote)
            }

            Section {
                HStack(spacing: Space.m) {
                    ForEach(JarvisLogo.Style.allCases) { logoTile($0) }
                }
                .padding(.vertical, Space.xs)
            } header: {
                Text("Logo")
            } footer: {
                FormNote("Uses your island colours. Point at one to see it move.")
            }

            Section {
                Picker("Language and accent", selection: $jarvis.speechLanguage) {
                    Text("Automatic (most accurate)").tag("")
                    ForEach(languages, id: \.id) { Text($0.name).tag($0.id) }
                }
                Toggle("Use the Mac's microphone with Bluetooth headphones", isOn: $jarvis.avoidBluetoothMic)
                LabeledContent("Dictation") {
                    switch jarvis.dictationStatus {
                    case .preparing: Text("Getting ready…").foregroundStyle(Palette.textSecondary)
                    case .modern: Label("Newest Apple engine", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    case .classic: Text("Older Apple engine").foregroundStyle(Palette.textSecondary)
                    }
                }
            } header: {
                Text("Listening")
            } footer: {
                FormNote("Automatic uses US English for any kind of English, because Apple's US version made the fewest mistakes in tests, also with other accents. If \(Persona.current.name) still mishears you, try the one closest to how you speak. He also listens out for the names of your apps, and your contacts if Ultima may see them. Bluetooth microphones sound like a phone call, so the Mac's own usually hears you better.")
            }

            PhoneSection()

            Section("Permissions") {
                status("Microphone and speech recognition", ok: micOK,
                       button: "Allow…") { jarvis.requestAccess { ok in micOK = ok } }
                if let problem = jarvis.lastProblem { FormNote(problem) }
                status("Accessibility (your talk key, and clicking and typing for you)", ok: axOK, button: "Allow…") { requestAccessibility() }
                status("Screen Recording (to see apps without labelled buttons)", ok: screenOK, button: "Allow…") {
                    // The first time macOS shows its own prompt; after that only System Settings can change it.
                    if !CGRequestScreenCaptureAccess() {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
                    }
                }
                FormNote("\(Persona.current.name) only listens while you hold the key, and only looks at your screen while doing something you asked for. Screen Recording is optional; after allowing it, macOS may ask to reopen Ultima.")
            }

            Section {
                LabeledContent("Claude (your subscription)") {
                    switch claude.state {
                    case .signedIn: Label("Signed in", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    case .signedOut: Button("Sign In…") { claude.signIn() }
                    case .signingIn:
                        HStack(spacing: Space.s) {
                            ProgressView().controlSize(.small)
                            Text("Waiting for your browser…").foregroundStyle(Palette.textSecondary)
                            Button("Cancel") { claude.cancelSignIn() }
                        }
                    case .notInstalled: Label("Not installed", systemImage: "xmark.circle").foregroundStyle(Palette.textSecondary)
                    case .unknown: Text("Checking…").foregroundStyle(Palette.textSecondary)
                    }
                }
                if claude.state == .signedOut {
                    FormNote(claude.problem ?? "Your sign-in has run out, so \(Persona.current.name) can only do quick commands. Click Sign In, then Authorize on the page that opens. No API key needed.")
                }
                Picker("Claude model", selection: $jarvis.smartModel) {
                    Text("Fast").tag(false)
                    Text("Smartest").tag(true)
                }
                .pickerStyle(.segmented)
                status("Apple's on-device model (offline answers)", ok: jarvis.appleReady, button: nil) {}
                if !jarvis.claudeReady {
                    FormNote("Install Claude Code by pasting this into Terminal, then come back here to sign in.")
                    CommandToCopy(command: "curl -fsSL https://claude.ai/install.sh | bash")
                }
            } header: {
                Text("Brain")
            } footer: {
                FormNote("Everyday requests (volume, brightness, apps, windows, timers, music, Wi‑Fi, sums…) run instantly on this Mac. Anything else goes to Claude using your Claude subscription, no API keys. For jobs inside an app or website, the buttons and text of the app in front (and sometimes a picture of its window) go to Claude while it works. Press Esc or your talk key to stop it. \(Persona.current.name) asks first as you chose under Asking First, never types passwords, and never touches Photos Taken. Documents and your screen are only sent when you ask about them, and never in a request that can also reach the web. Claude starts getting ready when you press your talk key, but nothing is sent until you have asked. Fast and Smartest take about the same time. Smartest plans better but may use up your Claude limits sooner, and is always used for jobs inside apps.")
            }

            Section {
                TextField("Your city", text: $city, prompt: Text(Assistant.clockCity))
            } header: {
                Text("Weather")
            } footer: {
                FormNote("Leave it empty to use \(Assistant.clockCity), from your Mac's clock. Only the city goes to the weather service, never your exact location. Weather data by Open-Meteo.com.")
            }

            Section {
                ForEach(MyApps.kinds) { k in
                    Picker(k.title, selection: Binding(get: { jarvis.myApps[k.id] ?? "" }, set: { jarvis.myApps[k.id] = $0.isEmpty ? nil : $0 })) {
                        Text("Automatic").tag("")
                        ForEach(appChoices(k.id), id: \.self) { Text($0).tag($0) }
                    }
                }
            } header: {
                Text("My Apps")
            } footer: {
                FormNote("\(Persona.current.name) uses these instead of Apple's. You can also just tell him: “use Folio for notes”. Say “Apple Notes” when you do mean Apple's.")
            }

            Section {
                if reminders.list.isEmpty {
                    Text("None yet. Try “remind me to stretch in 20 minutes” or “every weekday at 8, sum up the tech news”.")
                        .foregroundStyle(Palette.textSecondary)
                }
                ForEach(reminders.list) { r in
                    HStack {
                        Glyph(r.isRoutine ? "gearshape.arrow.triangle.2.circlepath" : "bell")
                            .foregroundStyle(Palette.textSecondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(r.text)
                            Text(r.paused ? "Paused" : r.schedule.spoken().prefix(1).uppercased() + r.schedule.spoken().dropFirst())
                                .font(.callout).foregroundStyle(Palette.textSecondary)
                        }
                        Spacer()
                        if !r.schedule.every.isEmpty { Button(r.paused ? "Resume" : "Pause") { reminders.setPaused(r.id, !r.paused) } }
                        Button { reminders.remove(r.id) } label: { Glyph("minus.circle.fill") }
                            .buttonStyle(BoxButtonStyle(least: 24)).foregroundStyle(Palette.textSecondary)
                            .foregroundStyle(.red)
                            .accessibilityLabel("Delete")
                    }
                }
            } header: {
                Text("Reminders and Routines")
            } footer: {
                FormNote("Routines are jobs \(Persona.current.name) does by himself. They can look things up, write documents and change simple settings, but never click, type, send or delete. Ultima has to be open; anything missed appears when your Mac is back.")
            }

            Section("Voice") {
                Toggle("Speak replies", isOn: $jarvis.speakReplies)
                Picker("Speak", selection: $jarvis.spokenPart) { ForEach(SpokenPart.allCases, id: \.self) { Text($0.title).tag($0) } }
                    .disabled(!jarvis.speakReplies)
                FormNote(partNote)
                Picker("Voice", selection: Binding(get: { jarvis.voiceID ?? "" }, set: { jarvis.voiceID = $0.isEmpty ? nil : $0 })) {
                    Text("Automatic (best installed)").tag("")
                    if natural.state == .ready || jarvis.voiceID?.hasPrefix("natural.") == true {
                        ForEach(NaturalVoice.choices) { Text($0.name).tag($0.id) }
                    }
                    ForEach(voices, id: \.id) { Text($0.name).tag($0.id) }
                }
                .disabled(!jarvis.speakReplies)
                if jarvis.persona == .ultron {
                    Toggle("Metallic sound", isOn: $jarvis.metalVoice).disabled(!jarvis.speakReplies)
                }
                Button("Preview Voice") { jarvis.previewVoice() }
                    .disabled(!jarvis.speakReplies)
                naturalVoice
            }

            Section {
                if memory.facts.isEmpty {
                    Text("Nothing yet. Say “remember that…” and \(Persona.current.name) will keep it here.")
                        .foregroundStyle(Palette.textSecondary)
                }
                ForEach(memory.facts, id: \.self) { fact in
                    HStack {
                        Text(fact)
                        Spacer()
                        Button { memory.forget(fact) } label: { Glyph("minus.circle.fill") }
                            .buttonStyle(BoxButtonStyle(least: 24)).foregroundStyle(Palette.textSecondary)
                            .foregroundStyle(.red)
                    }
                }
                ForEach(memory.skills) { s in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("How to: \(s.name)")
                            Text(s.how).font(.callout).foregroundStyle(Palette.textSecondary).lineLimit(3)
                        }
                        Spacer()
                        Button { memory.unlearn(s.name) } label: { Glyph("minus.circle.fill") }
                            .buttonStyle(BoxButtonStyle(least: 24)).foregroundStyle(Palette.textSecondary)
                            .foregroundStyle(.red)
                            .accessibilityLabel("Forget")
                    }
                }
                Button("Clear Memory…", role: .destructive) { confirmClear = true }
                    .disabled(memory.facts.isEmpty && memory.skills.isEmpty)
                    .confirmationDialog("Forget everything \(Persona.current.name) remembers?", isPresented: $confirmClear) {
                        Button("Forget Everything", role: .destructive) { memory.clear() }
                    }
            } header: {
                Text("Memory")
            } footer: {
                FormNote("Kept only on this Mac. \(Persona.current.name) also remembers the last few minutes of conversation so follow-ups like “turn it up more” work. Facts and the recent conversation are included when a request goes to Claude.")
            }
        }
        .onAppear { refresh(); claude.refresh(); apps = Assistant.installedApps() }
        .task { languages = await Assistant.speechLanguages() }
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in refresh() }
    }

    private var askNote: String {
        switch jarvis.askMode {
        case .never: return "\(Persona.current.name) does everything straight away, including sending messages, deleting, buying, running Terminal commands and shutting down. If he mishears you, or a web page misleads him, there's no chance to say no. He still never types passwords or touches Photos Taken. Press Esc or your talk key to stop him."
        case .risky: return "\(Persona.current.name) asks before sending, deleting, buying, submitting, Terminal commands and anything that can't be undone. Everything else happens straight away."
        case .always: return "\(Persona.current.name) asks once before each request that does something, and again before any risky step. Jobs inside an app are approved as a whole, not click by click. Questions and answers don't ask. No reply counts as no."
        }
    }

    /// Getting, or letting go of, the natural voice.
    @ViewBuilder private var naturalVoice: some View {
        switch natural.state {
        case .missing, .failed:
            LabeledContent("Natural voice") { Button("Download (360 MB)") { natural.install() } }
            if case .failed(let why) = natural.state { Text(why).foregroundStyle(Palette.warning) }
            FormNote("Apple's voices sound robotic. This one sounds like a person and runs on your Mac, so nothing he says is sent anywhere.")
        case .downloading(let p):
            LabeledContent("Downloading the natural voice") {
                HStack { ProgressView(value: p).frame(width: 140); Text("\(Int(p * 100))%").monospacedDigit(); Button("Stop") { natural.cancel() } }
            }
        case .unpacking:
            LabeledContent("Natural voice") { HStack { ProgressView().controlSize(.small); Text("Setting up…") } }
        case .ready:
            LabeledContent("Natural voice") { HStack { Text("Installed"); Button("Remove") { natural.remove() } } }
            FormNote("\(jarvis.persona == .ultron ? "Automatic uses Michael." : "Pick one of the natural voices above to use it.") It runs on your Mac, and only while \(Persona.current.name) talks, when it takes about 800 MB of memory.")
        }
    }

    private var partNote: String {
        switch jarvis.spokenPart {
        case .whole: return "\(Persona.current.name) reads out everything he answers."
        case .first: return "You hear the first sentence. The rest is there to read in the island."
        case .word: return "You only hear “Very well”, “Done” or “\(SpokenPart.word.say("This is what I found for you.", .answer, as: .current) ?? "")” The answer itself is there to read in the island."
        }
    }

    private func appChoices(_ kind: String) -> [String] {
        // Keeps showing your choice even if that app was removed.
        let mine = jarvis.myApps[kind].map { [$0] } ?? []
        return apps + mine.filter { !apps.contains($0) }
    }

    private func refresh() {
        if voices.isEmpty { voices = Assistant.voices() }
        micOK = jarvis.hasMicAccess
        axOK = AXIsProcessTrusted()
        screenOK = CGPreflightScreenCaptureAccess()
    }

    private func logoTile(_ style: JarvisLogo.Style) -> some View {
        let chosen = appearance.jarvisLogo == style
        return Button { appearance.jarvisLogo = style } label: {
            VStack(spacing: Space.s) {
                LogoPreview(style: style, colors: [appearance.startColor, appearance.endColor])
                    .frame(maxWidth: .infinity)
                    .frame(height: 84)
                    .background(Box(Radius.medium).fill(.black))
                    .overlay(Box(Radius.medium)
                        .strokeBorder(chosen ? Color.accentColor : Color.white.opacity(0.1), lineWidth: chosen ? 2.5 : 1))
                Text(style.title).uiFont(12, chosen ? .semibold : .regular)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(BoxButtonStyle())
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    @ViewBuilder
    private func status(_ title: String, ok: Bool, button: String?, action: @escaping () -> Void) -> some View {
        LabeledContent(title) {
            if ok {
                Label("Ready", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else if let button {
                Button(button, action: action)
            } else {
                Label("Not set up", systemImage: "xmark.circle").foregroundStyle(Palette.textSecondary)
            }
        }
    }
}

/// One logo choice: still, and running while the pointer is over it.
struct LogoPreview: View {
    let style: JarvisLogo.Style
    let colors: [Color]
    @StateObject private var voice = VoiceLevel()
    @State private var hovering = false

    var body: some View {
        JarvisLogo(style: style, voice: voice, phase: hovering ? .thinking : .answer, colors: colors)
            .frame(width: 52, height: 52)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}

/// Settings › Ultron › Phone: switching the link on and showing the code the phone scans.
private struct PhoneSection: View {
    @ObservedObject private var link = PhoneLink.shared
    @State private var showing = false
    @State private var forgetting = false

    var body: some View {
        Section {
            Toggle("Let my phone use this Mac's Claude", isOn: Binding(get: { link.on }, set: { link.set($0); if !$0 { showing = false } }))
            if let p = link.problem { FormNote(p) }
            if link.on {
                if let d = link.lastSeen { LabeledContent("Last used", value: d.formatted(date: .abbreviated, time: .shortened)) }
                if showing, let image = link.code() {
                    HStack {
                        Spacer()
                        Image(nsImage: image).interpolation(.none).resizable().frame(width: 230, height: 230).padding(12).background(Color.white)
                        Spacer()
                    }
                    FormNote("In the \(Persona.current.name) app on your phone, tap “Scan the code”. Don't share this code: whoever has it can use your Claude.")
                }
                HStack {
                    Button(showing ? "Hide Code" : "Show Code") { showing.toggle() }
                    Button("Unlink Phones…") { forgetting = true }
                }
            }
        } header: {
            Text("Phone")
        } footer: {
            FormNote("Your phone must be on the same Wi-Fi, and this Mac awake. What you ask, and what's on your phone's screen during a request, goes through this Mac to Claude, encrypted on the way. The phone can't open, see or control anything on the Mac.")
        }
        .confirmationDialog("Unlink your phones?", isPresented: $forgetting) {
            Button("Unlink", role: .destructive) { link.forgetPhones(); showing = false }
        } message: { Text("They'll need to scan a new code.") }
    }
}
