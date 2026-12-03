import SwiftUI
import AppKit
import SystemKit
import DesignSystem

/// Click, then press a new key combination. Escape cancels.
struct ShortcutRecorder: View {
    @Binding var combo: KeyCombo
    var onChange: (KeyCombo) -> Bool    // returns false if the combo couldn't be registered

    @State private var recording = false
    @State private var monitor: Any?
    @State private var failed = false

    var body: some View {
        Button {
            recording ? stop() : start()
        } label: {
            HStack(spacing: 3) {
                if recording {
                    Text("Press a shortcut…")
                        .font(Typography.body)
                        .foregroundStyle(Palette.accent)
                } else {
                    ForEach(Array(combo.glyphs.enumerated()), id: \.offset) { Keycap($0.element) }
                }
            }
            .padding(.horizontal, Space.s)
            .frame(minWidth: 120, minHeight: 28)
            .background(
                RoundedRectangle(cornerRadius: Radius.small + 1, style: .continuous)
                    .strokeBorder(recording ? Palette.accent : (failed ? Palette.danger : Palette.hairline), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .help(failed ? "That shortcut is taken by another app." : "Click to change")
        .onDisappear(perform: stop)
    }

    private func start() {
        recording = true
        failed = false
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { stop(); return nil }  // Escape
            guard let newCombo = KeyCombo(event: event) else { NSSound.beep(); return nil }
            let old = combo
            combo = newCombo
            if !onChange(newCombo) {
                combo = old
                _ = onChange(old)
                failed = true
            }
            stop()
            return nil
        }
    }

    private func stop() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
