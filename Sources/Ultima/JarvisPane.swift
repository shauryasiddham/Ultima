import SwiftUI
import ApplicationServices
import DesignSystem
import Assistant

/// Settings › Jarvis: talk key, voice, brain, permissions and memory.
struct JarvisPane: View {
    @ObservedObject var jarvis: Assistant
    @ObservedObject var memory: AssistantMemory
    let applyAccessibility: () -> Void
    let requestAccessibility: () -> Void
    @State private var voices: [(id: String, name: String)] = []
    @State private var micOK = false
    @State private var axOK = false
    @State private var confirmClear = false

    init(jarvis: Assistant, applyAccessibility: @escaping () -> Void, requestAccessibility: @escaping () -> Void) {
        self.jarvis = jarvis
        memory = jarvis.memory
        self.applyAccessibility = applyAccessibility
        self.requestAccessibility = requestAccessibility
    }

    var body: some View {
        Form {
            Section {
                Toggle("Jarvis", isOn: $jarvis.enabled)
                    .onChange(of: jarvis.enabled) { _, _ in applyAccessibility() }
                Picker("Talk key", selection: $jarvis.talkKey) {
                    ForEach(TalkKey.Key.allCases) { Text($0.title).tag($0) }
                }
                .onChange(of: jarvis.talkKey) { _, _ in applyAccessibility() }
                .disabled(!jarvis.enabled)
            } footer: {
                FormNote(jarvis.talkKey == .off
                    ? "Click the waveform in the island, run “Talk to Jarvis” in the command bar, or type a request and press Tab."
                    : "Hold \(jarvis.talkKey.short), speak, and let go. A quick tap does nothing, so the key still works normally. You can also type a request in the command bar and press Tab.")
            }

            Section("Permissions") {
                status("Microphone and speech recognition", ok: micOK,
                       button: "Allow…") { jarvis.requestAccess { ok in micOK = ok } }
                if let problem = jarvis.lastProblem { FormNote(problem) }
                status("Accessibility (to notice your talk key)", ok: axOK, button: "Allow…") { requestAccessibility() }
                FormNote("Jarvis only listens while you hold the key. Speech is turned into text on this Mac when it can be.")
            }

            Section {
                status("Claude (for anything that isn't a quick command)", ok: jarvis.claudeReady, button: nil) {}
                Picker("Claude model", selection: $jarvis.smartModel) {
                    Text("Fast").tag(false)
                    Text("Smartest").tag(true)
                }
                .pickerStyle(.segmented)
                status("Apple's on-device model (offline answers)", ok: jarvis.appleReady, button: nil) {}
                if !jarvis.claudeReady {
                    FormNote("Install Claude Code by pasting this into Terminal, then run “claude” once to sign in.")
                    CommandToCopy(command: "curl -fsSL https://claude.ai/install.sh | bash")
                }
            } header: {
                Text("Brain")
            } footer: {
                FormNote("Everyday requests (volume, brightness, apps, windows, timers, music, Wi‑Fi…) run instantly on this Mac. Anything else goes to Claude using your Claude subscription, no API keys. Claude can only choose from Ultima's fixed list of actions; it can't run scripts. Quitting all apps, emptying the Trash, restarting, shutting down and logging out always ask first. Fast answers in about 3 seconds; Smartest takes a little longer.")
            }

            Section("Voice") {
                Toggle("Speak replies", isOn: $jarvis.speakReplies)
                Picker("Voice", selection: Binding(get: { jarvis.voiceID ?? "" }, set: { jarvis.voiceID = $0.isEmpty ? nil : $0 })) {
                    Text("Automatic (best installed)").tag("")
                    ForEach(voices, id: \.id) { Text($0.name).tag($0.id) }
                }
                .disabled(!jarvis.speakReplies)
                Button("Preview Voice") { jarvis.previewVoice() }
                    .disabled(!jarvis.speakReplies)
                FormNote("For a more natural voice, download an Enhanced or Premium voice in System Settings › Accessibility › Spoken Content › System Voice › Manage Voices, then pick it here.")
            }

            Section {
                if memory.facts.isEmpty {
                    Text("Nothing yet. Say “remember that…” and Jarvis will keep it here.")
                        .foregroundStyle(Palette.textSecondary)
                }
                ForEach(memory.facts, id: \.self) { fact in
                    HStack {
                        Text(fact)
                        Spacer()
                        Button { memory.forget(fact) } label: { Image(systemName: "minus.circle.fill") }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.red)
                    }
                }
                Button("Clear Memory…", role: .destructive) { confirmClear = true }
                    .disabled(memory.facts.isEmpty)
                    .confirmationDialog("Forget everything Jarvis remembers?", isPresented: $confirmClear) {
                        Button("Forget Everything", role: .destructive) { memory.clear() }
                    }
            } header: {
                Text("Memory")
            } footer: {
                FormNote("Kept only on this Mac. Jarvis also remembers the last few minutes of conversation so follow-ups like “turn it up more” work. Facts and the recent conversation are included when a request goes to Claude.")
            }
        }
        .onAppear(perform: refresh)
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in refresh() }
    }

    private func refresh() {
        if voices.isEmpty { voices = Assistant.voices() }
        micOK = jarvis.hasMicAccess
        axOK = AXIsProcessTrusted()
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
