import SwiftUI
import ApplicationServices
import DesignSystem
import SystemKit
import Island

/// Settings › Controls: volume and brightness pop-ups, cleaning mode, Bluetooth while asleep, device alerts.
struct ControlsPane: View {
    @ObservedObject var controls: SystemControls
    let applyAccessibility: () -> Void
    let requestAccessibility: () -> Void
    var previewDevice: () -> Void = {}
    @State private var trusted = AXIsProcessTrusted()
    private let check = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            Section {
                Toggle("Use Ultima's volume and brightness pop-ups", isOn: $controls.replaceSystemHUD)
                if controls.replaceSystemHUD {
                    if trusted {
                        LabeledContent("Status") {
                            Text(controls.keyTapActive ? "On: Apple's pop-up is replaced" : "Starting…")
                                .foregroundStyle(controls.keyTapActive ? Palette.success : Palette.textSecondary)
                        }
                    } else {
                        HStack {
                            Label("Needs Accessibility", systemImage: "exclamationmark.triangle.fill").foregroundStyle(Palette.warning)
                            Spacer()
                            Button("Allow…") { requestAccessibility() }
                        }
                    }
                }
            } header: {
                Text("Volume and brightness")
            } footer: {
                FormNote("The volume, brightness and keyboard-light keys show an animated slider in the island instead of Apple's pop-up. Ultima only listens for those special keys, never for typing. Without Accessibility, the island still animates volume changes, next to Apple's pop-up.")
            }

            Section {
                LabeledContent("Ends by itself after") {
                    Picker("", selection: $controls.cleaningMinutes) {
                        Text("1 minute").tag(1.0)
                        Text("2 minutes").tag(2.0)
                        Text("5 minutes").tag(5.0)
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                Button("Start Cleaning Mode") { controls.startCleaning() }
            } header: {
                Text("Cleaning mode")
            } footer: {
                FormNote("Turns the keyboard off so you can wipe it. Click Done in the island to finish early; the trackpad keeps working. The power button and Touch ID can't be blocked. Also in the island's Controls and Apps pages, and as “Clean Keyboard” in the command bar.")
            }

            Section {
                Toggle("Turn Bluetooth off while my Mac sleeps", isOn: $controls.bluetoothOffWhileAsleep)
                Toggle("Animate devices connecting, charging and drives", isOn: $controls.deviceAlerts)
                if controls.deviceAlerts {
                    Button("Preview with my headphones") { previewDevice() }
                }
            } header: {
                Text("Bluetooth and devices")
            } footer: {
                FormNote("Bluetooth comes back on as soon as your Mac wakes (a Bluetooth keyboard or mouse can't wake it while it sleeps). Connection alerts show headphones, earbuds, speakers and mice with their own icon, and the battery level when the device reports it to macOS. macOS asks once for Bluetooth access.")
            }
        }
        .onReceive(check) { _ in
            let t = AXIsProcessTrusted()
            if t != trusted {
                trusted = t
                if t { applyAccessibility() }
            }
        }
    }
}
