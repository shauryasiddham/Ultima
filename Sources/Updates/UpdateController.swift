import AppKit
import Sparkle

/// Wraps Sparkle. Checks at launch and every 4 hours (Info.plist: SUScheduledCheckInterval);
/// when an update exists, shows Sparkle's window with release notes and a one-click Install.
/// Every download is verified against Ultima's EdDSA public key before it's installed.
public final class UpdateController: NSObject, ObservableObject {
    private var controller: SPUStandardUpdaterController!
    @Published public private(set) var canCheck = false

    public override init() {
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: self)
        // Only run inside a real, configured app bundle (not during `swift run` or tests).
        guard Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil else { return }
        controller.startUpdater()
        controller.updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
        // Check once shortly after launch (quietly; a window only appears if there's an update).
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let updater = self?.controller.updater, updater.automaticallyChecksForUpdates else { return }
            updater.checkForUpdatesInBackground()
        }
    }

    public func checkForUpdates() {
        NSApp.activate(ignoringOtherApps: true)
        controller.checkForUpdates(nil)
    }

    public var automaticallyChecks: Bool {
        get { controller.updater.automaticallyChecksForUpdates }
        set {
            objectWillChange.send()
            controller.updater.automaticallyChecksForUpdates = newValue
        }
    }

    public var lastCheck: Date? { controller.updater.lastUpdateCheckDate }

    public var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
    }
}

extension UpdateController: SPUStandardUserDriverDelegate {
    // Ultima lives in the menu bar, so bring the update window to the front when it appears.
    public var supportsGentleScheduledUpdateReminders: Bool { true }

    public func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        NSApp.activate(ignoringOtherApps: true)
    }
}
