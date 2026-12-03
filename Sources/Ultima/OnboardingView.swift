import SwiftUI
import SystemKit
import DesignSystem

/// First run: three calm steps. Permissions are NOT requested here; each one is asked for
/// the first time a feature actually needs it, with a plain explanation.
struct OnboardingView: View {
    let applyHotKey: () -> Bool
    let finish: () -> Void

    @ObservedObject private var prefs = Preferences.shared
    @State private var step = 0

    var body: some View {
        ZStack {
            GlassBackground(.underWindowBackground).ignoresSafeArea()
            VStack(spacing: 0) {
                Group {
                    switch step {
                    case 0: welcome
                    case 1: shortcut
                    default: privacy
                    }
                }
                .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                        removal: .move(edge: .leading).combined(with: .opacity)))
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                HStack {
                    HStack(spacing: 6) {
                        ForEach(0..<3) { i in
                            Capsule()
                                .fill(i == step ? Palette.accent : Palette.hairline)
                                .frame(width: i == step ? 18 : 6, height: 6)
                        }
                    }
                    Spacer()
                    if step > 0 {
                        Button("Back") { go(step - 1) }.buttonStyle(QuietButtonStyle())
                    }
                    Button(step == 2 ? "Start Using Ultima" : "Continue") {
                        step == 2 ? finish() : go(step + 1)
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                }
                .padding(Space.xl)
            }
        }
        .frame(width: 560, height: 520)
    }

    private func go(_ s: Int) {
        withAnimation(Motion.adaptive(Motion.smooth)) { step = s }
    }

    private var welcome: some View {
        VStack(spacing: Space.l) {
            ZStack {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(LinearGradient(colors: [Palette.accent, Color.purple], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 96, height: 96)
                    .elevation(Elevation.card)
                Image(systemName: "sparkle.magnifyingglass")
                    .font(.system(size: 44, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .padding(.bottom, Space.s)
            Text("Welcome to Ultima")
                .font(Typography.display)
            Text("A faster way to find anything, run anything,\nand keep your Mac calm.")
                .font(.system(size: 15))
                .multilineTextAlignment(.center)
                .foregroundStyle(Palette.textSecondary)
        }
        .padding(Space.xxl)
    }

    private var shortcut: some View {
        VStack(spacing: Space.l) {
            Text("One shortcut, everywhere")
                .font(Typography.title)
            Text("Press it from any app to open the command bar.\nClick below to choose a different one.")
                .multilineTextAlignment(.center)
                .foregroundStyle(Palette.textSecondary)
            ShortcutRecorder(combo: $prefs.hotKey) { _ in applyHotKey() }
                .scaleEffect(1.4)
                .padding(.vertical, Space.l)
            VStack(alignment: .leading, spacing: Space.s) {
                tip("arrow.up.arrow.down", "Use ↑ ↓ to move and ↩ to open")
                tip("command", "Hold ⌘ ↩ to show a file in Finder")
                tip("equal", "Type math or “10 km to mi” for instant answers")
            }
        }
        .padding(Space.xxl)
    }

    private var privacy: some View {
        VStack(spacing: Space.l) {
            Image(systemName: "lock.shield")
                .font(.system(size: 40, weight: .regular))
                .foregroundStyle(Palette.accent)
            Text("Private by design")
                .font(Typography.title)
            Text("Everything Ultima learns stays on this Mac. When a feature needs a permission, like Accessibility for the window switcher, Ultima will ask at that moment and explain why. Never before.")
                .multilineTextAlignment(.center)
                .foregroundStyle(Palette.textSecondary)
                .frame(maxWidth: 400)
        }
        .padding(Space.xxl)
    }

    private func tip(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: Space.m) {
            Image(systemName: symbol)
                .frame(width: 20)
                .foregroundStyle(Palette.accent)
            Text(text).foregroundStyle(Palette.textSecondary)
        }
        .font(Typography.body)
    }
}
