import AppKit
import SwiftUI
import SystemKit
import UltimaCore

/// System Settings panes and built-in commands. These don't change at runtime.
enum StaticCatalog {

    struct Pane {
        let title: String
        let symbol: String
        let tint: Color
        let target: String          // extension id or legacy pane URL suffix
        let keywords: [String]
    }

    // Pane ids for macOS 14+ System Settings. Unknown ids just open System Settings at its top level.
    static let panes: [Pane] = [
        Pane(title: "Wi-Fi", symbol: "wifi", tint: .blue, target: "com.apple.wifi-settings-extension", keywords: ["wireless", "network"]),
        Pane(title: "Bluetooth", symbol: "dot.radiowaves.left.and.right", tint: .blue, target: "com.apple.BluetoothSettings", keywords: ["headphones", "airpods"]),
        Pane(title: "Network", symbol: "network", tint: .blue, target: "com.apple.Network-Settings.extension", keywords: ["ethernet", "vpn", "dns", "proxy"]),
        Pane(title: "VPN", symbol: "lock.shield", tint: .blue, target: "com.apple.NetworkExtensionSettingsUI.NESettingsUIExtension", keywords: []),
        Pane(title: "Notifications", symbol: "bell.badge.fill", tint: .red, target: "com.apple.Notifications-Settings.extension", keywords: ["alerts", "banners"]),
        Pane(title: "Sound", symbol: "speaker.wave.2.fill", tint: .pink, target: "com.apple.Sound-Settings.extension", keywords: ["volume", "audio", "output", "input", "microphone"]),
        Pane(title: "Focus", symbol: "moon.fill", tint: .indigo, target: "com.apple.Focus-Settings.extension", keywords: ["do not disturb", "dnd"]),
        Pane(title: "Screen Time", symbol: "hourglass", tint: .indigo, target: "com.apple.Screen-Time-Settings.extension", keywords: []),
        Pane(title: "General", symbol: "gearshape.fill", tint: .gray, target: "com.apple.systempreferences.GeneralSettings", keywords: []),
        Pane(title: "About This Mac", symbol: "laptopcomputer", tint: .gray, target: "com.apple.SystemProfiler.AboutExtension", keywords: ["serial", "model", "specs", "version"]),
        Pane(title: "Software Update", symbol: "arrow.triangle.2.circlepath", tint: .gray, target: "com.apple.Software-Update-Settings.extension", keywords: ["upgrade", "macos"]),
        Pane(title: "Storage", symbol: "internaldrive.fill", tint: .gray, target: "com.apple.settings.Storage", keywords: ["disk", "space"]),
        Pane(title: "AirDrop & Handoff", symbol: "airplayaudio", tint: .blue, target: "com.apple.AirDrop-Handoff-Settings.extension", keywords: ["continuity"]),
        Pane(title: "Login Items", symbol: "list.bullet.rectangle", tint: .gray, target: "com.apple.LoginItems-Settings.extension", keywords: ["startup", "launch at login", "background"]),
        Pane(title: "Language & Region", symbol: "globe", tint: .blue, target: "com.apple.Localization-Settings.extension", keywords: ["locale"]),
        Pane(title: "Date & Time", symbol: "clock.fill", tint: .gray, target: "com.apple.Date-Time-Settings.extension", keywords: ["timezone", "clock"]),
        Pane(title: "Sharing", symbol: "square.and.arrow.up", tint: .gray, target: "com.apple.Sharing-Settings.extension", keywords: ["file sharing", "remote login", "ssh", "computer name"]),
        Pane(title: "Time Machine", symbol: "clock.arrow.circlepath", tint: .green, target: "com.apple.Time-Machine-Settings.extension", keywords: ["backup"]),
        Pane(title: "Startup Disk", symbol: "externaldrive.fill", tint: .gray, target: "com.apple.Startup-Disk-Settings.extension", keywords: []),
        Pane(title: "Appearance", symbol: "circle.lefthalf.filled", tint: .gray, target: "com.apple.Appearance-Settings.extension", keywords: ["dark mode", "light mode", "accent", "theme"]),
        Pane(title: "Accessibility", symbol: "accessibility", tint: .blue, target: "com.apple.Accessibility-Settings.extension", keywords: ["zoom", "voiceover", "reduce motion"]),
        Pane(title: "Control Center", symbol: "switch.2", tint: .gray, target: "com.apple.ControlCenter-Settings.extension", keywords: ["menu bar"]),
        Pane(title: "Siri & Apple Intelligence", symbol: "sparkles", tint: .purple, target: "com.apple.Siri-Settings.extension", keywords: ["siri", "ai"]),
        Pane(title: "Privacy & Security", symbol: "hand.raised.fill", tint: .blue, target: "com.apple.settings.PrivacySecurity.extension", keywords: ["permissions", "gatekeeper", "filevault"]),
        Pane(title: "Desktop & Dock", symbol: "dock.rectangle", tint: .gray, target: "com.apple.Desktop-Settings.extension", keywords: ["dock", "mission control", "stage manager", "hot corners"]),
        Pane(title: "Displays", symbol: "sun.max.fill", tint: .blue, target: "com.apple.Displays-Settings.extension", keywords: ["monitor", "resolution", "brightness", "night shift"]),
        Pane(title: "Wallpaper", symbol: "photo.fill", tint: .teal, target: "com.apple.Wallpaper-Settings.extension", keywords: ["background", "desktop picture"]),
        Pane(title: "Screen Saver", symbol: "sparkles.tv", tint: .teal, target: "com.apple.ScreenSaver-Settings.extension", keywords: []),
        Pane(title: "Battery", symbol: "battery.100", tint: .green, target: "com.apple.Battery-Settings.extension", keywords: ["energy", "power", "low power mode"]),
        Pane(title: "Lock Screen", symbol: "lock.fill", tint: .gray, target: "com.apple.Lock-Screen-Settings.extension", keywords: ["screen off", "require password"]),
        Pane(title: "Touch ID & Password", symbol: "touchid", tint: .red, target: "com.apple.Touch-ID-Settings.extension", keywords: ["fingerprint"]),
        Pane(title: "Users & Groups", symbol: "person.2.fill", tint: .gray, target: "com.apple.Users-Groups-Settings.extension", keywords: ["accounts"]),
        Pane(title: "Passwords", symbol: "key.fill", tint: .gray, target: "com.apple.Passwords-Settings.extension", keywords: []),
        Pane(title: "Internet Accounts", symbol: "at", tint: .blue, target: "com.apple.Internet-Accounts-Settings.extension", keywords: ["email", "google", "icloud"]),
        Pane(title: "Keyboard", symbol: "keyboard.fill", tint: .gray, target: "com.apple.Keyboard-Settings.extension", keywords: ["shortcuts", "input sources", "dictation"]),
        Pane(title: "Trackpad", symbol: "rectangle.and.hand.point.up.left.fill", tint: .gray, target: "com.apple.Trackpad-Settings.extension", keywords: ["gestures", "scroll", "tap to click"]),
        Pane(title: "Mouse", symbol: "computermouse.fill", tint: .gray, target: "com.apple.Mouse-Settings.extension", keywords: []),
        Pane(title: "Printers & Scanners", symbol: "printer.fill", tint: .gray, target: "com.apple.Print-Scanner-Settings.extension", keywords: []),
        // Privacy sub-panes Ultima itself may send you to.
        Pane(title: "Accessibility Permissions", symbol: "hand.raised.fill", tint: .blue, target: "com.apple.preference.security?Privacy_Accessibility", keywords: ["privacy"]),
        Pane(title: "Screen Recording Permissions", symbol: "rectangle.dashed.badge.record", tint: .blue, target: "com.apple.preference.security?Privacy_ScreenCapture", keywords: ["privacy"]),
        Pane(title: "Full Disk Access", symbol: "lock.doc.fill", tint: .blue, target: "com.apple.preference.security?Privacy_AllFiles", keywords: ["privacy"]),
        Pane(title: "Automation Permissions", symbol: "gearshape.2.fill", tint: .blue, target: "com.apple.preference.security?Privacy_Automation", keywords: ["privacy", "apple events"]),
    ]

    static func url(for pane: Pane) -> URL {
        URL(string: "x-apple.systempreferences:" + pane.target)!
    }

    struct Command {
        let id: String
        let title: String
        let subtitle: String
        let symbol: String
        let tint: Color
        let keywords: [String]
        let dangerous: Bool
        let perform: () -> Void
    }

    static func commands(openSettings: @escaping () -> Void,
                         notify: @escaping (String, Color, String, String?) -> Void = { _, _, _, _ in }) -> [Command] {
        [
            Command(id: "cmd:lock", title: "Lock Screen", subtitle: "Lock your Mac", symbol: "lock.fill", tint: .gray,
                    keywords: ["lock"], dangerous: false, perform: SystemActions.lockScreen),
            Command(id: "cmd:sleep", title: "Sleep", subtitle: "Put your Mac to sleep", symbol: "moon.zzz.fill", tint: .indigo,
                    keywords: ["sleep"], dangerous: false, perform: SystemActions.sleep),
            Command(id: "cmd:displaysleep", title: "Sleep Displays", subtitle: "Turn off the screen", symbol: "display", tint: .indigo,
                    keywords: ["screen off", "monitor off"], dangerous: false, perform: SystemActions.sleepDisplays),
            Command(id: "cmd:darkmode", title: "Toggle Dark Mode", subtitle: "Switch between light and dark", symbol: "circle.lefthalf.filled", tint: .gray,
                    keywords: ["dark mode", "light mode", "appearance", "theme"], dangerous: false, perform: { SystemActions.toggleDarkMode() }),
            Command(id: "cmd:emptytrash", title: "Empty Trash", subtitle: "Permanently erase items in the Trash", symbol: "trash.fill", tint: .gray,
                    keywords: ["delete", "bin"], dangerous: true, perform: {
                        SystemActions.emptyTrash { error in
                            if error == nil { notify("trash.fill", .gray, "Trash emptied", nil) }
                        }
                    }),
            Command(id: "cmd:screensaver", title: "Start Screen Saver", subtitle: "", symbol: "sparkles.tv", tint: .teal,
                    keywords: [], dangerous: false, perform: SystemActions.startScreenSaver),
            Command(id: "cmd:hideothers", title: "Hide Other Apps", subtitle: "Declutter everything but the current app", symbol: "eye.slash.fill", tint: .gray,
                    keywords: ["focus", "clean"], dangerous: false, perform: SystemActions.hideOtherApps),
            Command(id: "cmd:restart", title: "Restart", subtitle: "Apps are asked to quit normally first", symbol: "arrow.clockwise", tint: .orange,
                    keywords: ["reboot"], dangerous: true, perform: SystemActions.restart),
            Command(id: "cmd:shutdown", title: "Shut Down", subtitle: "Apps are asked to quit normally first", symbol: "power", tint: .red,
                    keywords: ["power off", "turn off"], dangerous: true, perform: SystemActions.shutDown),
            Command(id: "cmd:logout", title: "Log Out", subtitle: "Apps are asked to quit normally first", symbol: "rectangle.portrait.and.arrow.right", tint: .orange,
                    keywords: ["sign out"], dangerous: true, perform: SystemActions.logOut),
            Command(id: "cmd:wifi", title: "Toggle Wi-Fi", subtitle: "Turn Wi-Fi on or off", symbol: "wifi", tint: .blue,
                    keywords: ["wireless", "internet"], dangerous: false, perform: { SystemToggles.setWiFi(nil) }),
            Command(id: "cmd:bluetooth", title: "Toggle Bluetooth", subtitle: "Turn Bluetooth on or off", symbol: "dot.radiowaves.left.and.right", tint: .blue,
                    keywords: ["airpods", "headphones"], dangerous: false, perform: { SystemToggles.setBluetooth(nil) }),
            Command(id: "cmd:mute", title: "Toggle Mute", subtitle: "Silence or restore sound", symbol: "speaker.slash.fill", tint: .gray,
                    keywords: ["sound", "volume", "audio"], dangerous: false, perform: { SystemToggles.setMuted(nil) }),
            Command(id: "cmd:keepawake", title: "Keep Awake", subtitle: "Stop your Mac sleeping (run again to stop)", symbol: "cup.and.saucer.fill", tint: .brown,
                    keywords: ["caffeinate", "no sleep", "awake"], dangerous: false, perform: {
                        SystemToggles.toggleKeepAwake()
                        SystemToggles.isKeepingAwake
                            ? notify("cup.and.saucer.fill", .orange, "Keep Awake is on", "Your Mac won't sleep until you turn it off")
                            : notify("moon.zzz.fill", .indigo, "Keep Awake is off", "Your Mac can sleep normally again")
                    }),
            Command(id: "cmd:keepawake1h", title: "Keep Awake for 1 Hour", subtitle: "Stops on its own after an hour", symbol: "cup.and.saucer.fill", tint: .orange,
                    keywords: ["caffeinate", "no sleep", "awake", "hour"], dangerous: false, perform: {
                        SystemToggles.keepAwake(for: 3600)
                        let until = Date().addingTimeInterval(3600).formatted(date: .omitted, time: .shortened)
                        notify("cup.and.saucer.fill", .orange, "Keeping awake until \(until)", nil)
                    }),
            Command(id: "cmd:colorpicker", title: "Pick Color", subtitle: "Click anywhere on screen to copy its colour code", symbol: "eyedropper.full", tint: .pink,
                    keywords: ["colour", "color picker", "eyedropper", "hex", "sample"], dangerous: false, perform: { pickColor(notify: notify) }),
            Command(id: "cmd:hiddenfiles", title: "Toggle Hidden Files", subtitle: "Show or hide hidden files in Finder", symbol: "eye.fill", tint: .gray,
                    keywords: ["dotfiles", "show hidden", "finder"], dangerous: false, perform: {
                        SystemToggles.toggleHiddenFiles()
                        notify("eye.fill", .gray, "Hidden files toggled", "Finder restarts to apply it")
                    }),
            Command(id: "cmd:eject", title: "Eject All Disks", subtitle: "Safely eject external drives", symbol: "eject.fill", tint: .gray,
                    keywords: ["unmount", "usb", "drive"], dangerous: false, perform: {
                        SystemToggles.ejectAllDisks()
                        notify("eject.fill", .gray, "Ejecting drives", "Wait for them to disappear before unplugging")
                    }),
            Command(id: "cmd:copyip", title: "Copy IP Address", subtitle: "Your address on this network", symbol: "network", tint: .blue,
                    keywords: ["ip", "local address"], dangerous: false,
                    perform: {
                        if let ip = SystemToggles.localIPAddress() {
                            Paster.setPlainText(ip)
                            notify("network", .blue, "Copied \(ip)", nil)
                        } else {
                            notify("wifi.slash", .orange, "No network address", "You don't seem to be connected")
                        }
                    }),
            Command(id: "cmd:restartfinder", title: "Restart Finder", subtitle: "Fixes a stuck Finder", symbol: "face.smiling", tint: .blue,
                    keywords: ["relaunch"], dangerous: false, perform: { SystemToggles.restartApp(bundleID: "com.apple.finder") }),
            Command(id: "cmd:restartdock", title: "Restart Dock", subtitle: "Fixes a stuck Dock or Mission Control", symbol: "dock.rectangle", tint: .gray,
                    keywords: ["relaunch", "mission control"], dangerous: false, perform: { SystemToggles.restartApp(bundleID: "com.apple.dock") }),
            Command(id: "cmd:quitall", title: "Quit All Apps", subtitle: "Each app is asked to quit normally", symbol: "xmark.square.fill", tint: .red,
                    keywords: ["close all", "close everything"], dangerous: true, perform: quitAllApps),
            Command(id: "cmd:ultima-settings", title: "Ultima Settings", subtitle: "Preferences for Ultima", symbol: "slider.horizontal.3", tint: .indigo,
                    keywords: ["preferences", "config"], dangerous: false, perform: openSettings),
            Command(id: "cmd:ultima-quit", title: "Quit Ultima", subtitle: "", symbol: "xmark.circle.fill", tint: .gray,
                    keywords: ["exit"], dangerous: false, perform: { NSApp.terminate(nil) }),
        ]
    }

    /// Shows macOS's magnifier; the clicked colour's hex code is copied. Waits for the command bar to close first.
    static func pickColor(notify: @escaping (String, Color, String, String?) -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            NSColorSampler().show { picked in
                guard let c = picked?.usingColorSpace(.sRGB) else { return }
                let hex = ColorHex.string(red: Double(c.redComponent), green: Double(c.greenComponent), blue: Double(c.blueComponent))
                Paster.setPlainText(hex)
                notify("eyedropper.full", Color(nsColor: c), "Copied \(hex)", nil)
            }
        }
    }

    /// Asks every regular app (except Finder and Ultima) to quit, so each can save its work.
    static func quitAllApps() {
        let me = ProcessInfo.processInfo.processIdentifier
        for app in NSWorkspace.shared.runningApplications
        where app.activationPolicy == .regular && app.processIdentifier != me && app.bundleIdentifier != "com.apple.finder" {
            app.terminate()
        }
    }

    /// Rows that switch the bar into a focused mode.
    struct Mode {
        let prefix: String
        let title: String
        let symbol: String
        let tint: Color
        let keywords: [String]
    }

    static let modes: [Mode] = [
        Mode(prefix: "clip ", title: "Clipboard History", symbol: "doc.on.clipboard.fill", tint: .teal, keywords: ["paste", "copied"]),
        Mode(prefix: "win ", title: "Switch Window", symbol: "macwindow.on.rectangle", tint: .blue, keywords: ["windows", "switcher"]),
        Mode(prefix: "ps ", title: "Running Processes", symbol: "cpu.fill", tint: .orange, keywords: ["kill", "task manager", "activity"]),
        Mode(prefix: "ports", title: "Ports in Use", symbol: "point.3.connected.trianglepath.dotted", tint: .purple, keywords: ["localhost", "server", "listening"]),
        Mode(prefix: "define ", title: "Define a Word", symbol: "character.book.closed.fill", tint: .brown, keywords: ["dictionary", "meaning"]),
        Mode(prefix: "snip ", title: "Snippets", symbol: "text.quote", tint: .teal, keywords: ["text", "templates"]),
        Mode(prefix: "@", title: "Search Contacts", symbol: "person.crop.circle.fill", tint: .gray, keywords: ["people", "email", "phone"]),
    ]
}
