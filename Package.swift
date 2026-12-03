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
        // Feature: the command bar.
        .target(name: "CommandBar", dependencies: ["UltimaCore", "DesignSystem", "SystemKit", "Clipboard"], path: "Sources/CommandBar"),
        // Feature: auto-updates (Sparkle).
        .target(name: "Updates", dependencies: [.product(name: "Sparkle", package: "Sparkle")], path: "Sources/Updates"),
        // The app shell: menu bar item, settings, onboarding, wiring.
        .executableTarget(
            name: "Ultima",
            dependencies: ["UltimaCore", "DesignSystem", "SystemKit", "Clipboard", "CommandBar", "Updates"],
            path: "Sources/Ultima"
        ),
        .testTarget(name: "UltimaCoreTests", dependencies: ["UltimaCore"], path: "Tests/UltimaCoreTests"),
    ]
)
