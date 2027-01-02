import SwiftUI
import UltimaCore
import DesignSystem
import Island
import Assistant

/// Settings › Look: how all of Ultima looks, and its two colours.
struct LookPane: View {
    @ObservedObject var appearance: IslandAppearance

    var body: some View {
        Form {
            Section {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: Space.m)], spacing: Space.m) {
                    ForEach(Look.allCases) { tile($0) }
                }
                .padding(.vertical, Space.xs)
            } header: {
                Text("Style")
            } footer: {
                FormNote(appearance.look.about)
            }

            Section {
                LabeledContent("Theme") { ThemeColors(appearance: appearance) }
                IslandPreview(appearance: appearance)
                    .frame(height: 176)
                    .listRowInsets(EdgeInsets())
            } header: {
                Text("Colors")
            } footer: {
                FormNote("The style and colors apply everywhere: the island, command bar, pop-ups, cards and this window. Choosing Jarvis or Ultron (Settings › \(Persona.current.name)) also brings back the colors you last used with him.")
            }
        }
    }

    private func tile(_ look: Look) -> some View {
        let chosen = appearance.look == look
        return Button { appearance.look = look } label: {
            VStack(spacing: Space.s) {
                LookSample(look: look, colors: [appearance.startColor, appearance.endColor])
                    .frame(height: 104)
                    .clipShape(Box(Radius.medium))
                    .overlay(Box(Radius.medium).strokeBorder(chosen ? Palette.accent : Palette.hairline, lineWidth: chosen ? 3 : 1))
                Text(look.title).font(Font.ui(12.5, chosen ? .semibold : .regular, look: look))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(BoxButtonStyle())
        .accessibilityLabel(look.title)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// The colour choices, shown in Settings › Look and Settings › Island.
struct ThemeColors: View {
    @ObservedObject var appearance: IslandAppearance

    var body: some View {
        HStack(spacing: 2) {
            ForEach(IslandAppearance.presets) { preset in
                Button { appearance.apply(preset) } label: {
                    Dot()
                        .fill(LinearGradient(colors: [preset.startColor, preset.endColor], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 22, height: 22)
                        .overlay(Dot().strokeBorder(Color.primary.opacity(appearance.isSelected(preset) ? 0.9 : 0), lineWidth: 2).padding(-3))
                }
                .buttonStyle(BoxButtonStyle(least: 28))
                .help(preset.name)
                .accessibilityLabel(preset.name)
            }
            Divider().frame(height: 18).padding(.horizontal, 6)
            ColorPicker("Start color", selection: appearance.startBinding, supportsOpacity: false).labelsHidden()
            Spacer().frame(width: 6)
            ColorPicker("End color", selection: appearance.endBinding, supportsOpacity: false).labelsHidden()
        }
    }
}

/// A tiny command bar drawn in one look, over a pretend wallpaper.
private struct LookSample: View {
    let look: Look
    let colors: [Color]

    private var ink: Color { look == .terminal ? .neon : .white }

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.34, green: 0.38, blue: 0.5), Color(red: 0.16, green: 0.17, blue: 0.25)], startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    if look == .terminal { Text(">_") } else { Glyph("magnifyingglass", look: look) }
                    Text("Search").opacity(0.7)
                }
                .uiFont(10.5, .medium, look: look)
                .padding(.horizontal, 5)
                row("Safari", chosen: true)
                row("Music", chosen: false)
            }
            .foregroundStyle(ink)
            .padding(8)
            .background(PanelBackdrop(shape: Box(12, look: look), colors: colors, look: look, drawn: true))
            .frame(width: 118)
        }
        .environment(\.colorScheme, .dark)
    }

    private func row(_ name: String, chosen: Bool) -> some View {
        let shape = Box(5, look: look), a = colors[0], b = colors[1]
        return HStack(spacing: 5) {
            Box(3, look: look).fill(chosen ? ink.opacity(0.9) : ink.opacity(0.35)).frame(width: 9, height: 9)
            Text(name)
            Spacer(minLength: 0)
        }
        .uiFont(10, .medium, look: look)
        .padding(.horizontal, 5)
        .frame(height: 18)
        .background {
            if chosen {
                switch look {
                case .classic: shape.fill(LinearGradient(colors: [a.opacity(0.45), b.opacity(0.45)], startPoint: .leading, endPoint: .trailing))
                case .fancy:
                    shape.fill(LinearGradient(colors: [a, b], startPoint: .leading, endPoint: .trailing)).shadow(color: a.opacity(0.7), radius: 5)
                case .pixel: shape.fill(a.opacity(0.7)).overlay(shape.strokeBorder(.white, lineWidth: 1))
                case .terminal: shape.fill(Color.neon.opacity(0.2)).overlay(alignment: .leading) { Rectangle().fill(Color.neon).frame(width: 2) }
                case .minimal: shape.fill(.white.opacity(0.1))
                }
            }
        }
    }
}

// MARK: - Jarvis or Ultron

/// Changing who your assistant is swaps its name, manner, logo, voice and colours in one go. What you had chosen for
/// the other one is kept, so switching back restores it.
enum PersonaSwitch {
    private static let d = UserDefaults.standard
    private static func key(_ p: Persona) -> String { "personaStyle.\(p.rawValue)" }

    static func adopt(_ new: Persona, jarvis: Assistant, appearance: IslandAppearance) {
        let old = jarvis.persona
        guard new != old else { return }
        keep(old, jarvis: jarvis, appearance: appearance)
        jarvis.persona = new
        let s = d.dictionary(forKey: key(new))
        let usual: (start: UInt32, end: UInt32, logo: JarvisLogo.Style) = new == .ultron ? (0xE50914, 0x5A0308, .eyes) : (0x7C3AED, 0x0891B2, .reactor)
        appearance.start = (s?["start"] as? Int).map { UInt32($0) } ?? usual.start
        appearance.end = (s?["end"] as? Int).map { UInt32($0) } ?? usual.end
        appearance.jarvisLogo = (s?["logo"] as? String).flatMap(JarvisLogo.Style.init(rawValue:)) ?? usual.logo
        jarvis.voiceID = s?["voice"] as? String
    }

    private static func keep(_ p: Persona, jarvis: Assistant, appearance: IslandAppearance) {
        var s: [String: Any] = ["start": Int(appearance.start), "end": Int(appearance.end), "logo": appearance.jarvisLogo.rawValue]
        if let v = jarvis.voiceID { s["voice"] = v }
        d.set(s, forKey: key(p))
    }

    /// 3.0 brings Ultron, once. Everything you had chosen stays saved under Jarvis.
    static func introduceUltron(jarvis: Assistant, appearance: IslandAppearance) {
        guard !d.bool(forKey: "ultronIntroduced") else { return }
        d.set(true, forKey: "ultronIntroduced")
        jarvis.persona = .jarvis
        adopt(.ultron, jarvis: jarvis, appearance: appearance)
    }
}

/// The two to choose from, at the top of the assistant's own pane.
struct PersonaPicker: View {
    @ObservedObject var jarvis: Assistant
    @ObservedObject var appearance: IslandAppearance

    var body: some View {
        HStack(spacing: Space.m) {
            ForEach(Persona.allCases) { p in
                let chosen = jarvis.persona == p
                Button { PersonaSwitch.adopt(p, jarvis: jarvis, appearance: appearance) } label: {
                    HStack(spacing: Space.m) {
                        LogoPreview(style: p == .ultron ? .eyes : .reactor, colors: p == .ultron ? [IslandAppearance.presets[0].startColor, Color(red: 0.55, green: 0.02, blue: 0.05)] : [.purple, .cyan])
                            .frame(width: 64, height: 64)
                            .background(Box(Radius.medium).fill(.black))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.name).uiFont(15, .semibold)
                            Text(p.about).font(Typography.caption).foregroundStyle(Palette.textSecondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(Space.s)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .background(Box(Radius.medium).fill(chosen ? Palette.accentSoft : Palette.keycapFill))
                    .overlay(Box(Radius.medium).strokeBorder(chosen ? Palette.accent : .clear, lineWidth: 2))
                    .contentShape(Rectangle())
                }
                .buttonStyle(BoxButtonStyle())
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}
