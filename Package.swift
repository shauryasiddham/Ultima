// swift-tools-version:5.10
import PackageDescription

// Ultima is built as a Swift package (no .xcodeproj to maintain).
// scripts/build.sh turns the executable into a signed Ultima.app bundle.
let package = Package(
    name: "Ultima",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Ultima", targets: ["Ultima"])
    ],
    dependencies: [
        // Auto-updates. EdDSA-signed releases from GitHub.
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.0"),
    ],
    targets: [
        // Pure logic, no UI. Everything here is unit-tested.
        .target(name: "UltimaCore", path: "Sources/UltimaCore"),
        // Design tokens (color, type, spacing, motion) and shared components.
        .target(name: "DesignSystem", path: "Sources/DesignSystem"),
        // Thin wrappers over macOS system APIs (hotkeys, system actions, icons).
        .target(name: "SystemKit", dependencies: ["UltimaCore"], path: "Sources/SystemKit"),
        // Feature: clipboard history (local only).
        .target(name: "Clipboard", dependencies: ["UltimaCore"], path: "Sources/Clipboard"),
        // Feature: AI answers (Apple's on-device model, or the Gemini / Claude command-line tools). No API keys.
        .target(
            name: "AI", dependencies: ["UltimaCore"], path: "Sources/AI",
            // Apple's model needs macOS 26; weak-linking lets Ultima still run on macOS 14 and 15 without it.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-weak_framework", "-Xlinker", "FoundationModels"])]
        ),
        // Feature: the command bar.
        .target(name: "CommandBar", dependencies: ["UltimaCore", "DesignSystem", "SystemKit", "Clipboard", "AI"], path: "Sources/CommandBar"),
        // Feature: the Dynamic Island.
        .target(name: "Island", dependencies: ["UltimaCore", "DesignSystem", "SystemKit", "AI"], path: "Sources/Island"),
        // Catches Objective-C exceptions from Apple APIs so they can't crash the app.
        .target(name: "ObjCSafety", path: "Sources/ObjCSafety"),
        // Feature: Jarvis, the voice assistant (hold a key, speak; Claude Code CLI for hard requests).
        .target(
            name: "Assistant", dependencies: ["UltimaCore", "DesignSystem", "SystemKit", "Island", "ObjCSafety"], path: "Sources/Assistant",
            linkerSettings: [.unsafeFlags(["-Xlinker", "-weak_framework", "-Xlinker", "FoundationModels"])]
        ),
        // Feature: quit apps you've stopped using.
        .target(name: "AutoQuit", dependencies: ["UltimaCore"], path: "Sources/AutoQuit"),
        // Fan and temperature sensors (read-only for the app; shared with the fan helper).
        .target(name: "Sensors", path: "Sources/Sensors"),
        // Feature: fan monitor and profiles.
        .target(name: "Fans", dependencies: ["UltimaCore", "Sensors"], path: "Sources/Fans"),
        // Optional root helper that changes fan speed within Apple's limits (installed once with sudo).
        .executableTarget(name: "UltimaFanHelper", dependencies: ["Sensors"], path: "Sources/UltimaFanHelper"),
        // Speaks with the natural voice (loads the engine that Settings downloads; runs only while it talks).
        .executableTarget(name: "UltimaVoice", path: "Sources/UltimaVoice"),
        // Feature: auto-updates (Sparkle).
        .target(name: "Updates", dependencies: [.product(name: "Sparkle", package: "Sparkle")], path: "Sources/Updates"),
        // The app shell: menu bar item, settings, onboarding, wiring.
        .executableTarget(
            name: "Ultima",
            dependencies: ["UltimaCore", "DesignSystem", "SystemKit", "Clipboard", "AI", "CommandBar", "Island",
                           "AutoQuit", "Fans", "Updates", "Assistant"],
            path: "Sources/Ultima"
        ),
        .testTarget(name: "UltimaCoreTests", dependencies: ["UltimaCore"], path: "Tests/UltimaCoreTests"),
    ]
)
