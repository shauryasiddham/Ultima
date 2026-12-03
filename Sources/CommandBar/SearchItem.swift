import AppKit
import SwiftUI

/// One row in the command bar.
public struct SearchItem: Identifiable {
    public enum Icon {
        case path(String)                 // app/file icon from Finder
        case symbol(String, Color)        // SF Symbol in a tinted tile
    }

    public enum Style {
        case standard
        case answer                       // big inline result (calculator, conversion)
        case detail                       // title plus a few lines of text (definitions)
    }

    /// An action the row can perform. The first is the Return action; others are on modifiers.
    public struct Action {
        public enum Trigger: Equatable { case primary, command, option, shift }
        public let title: String
        public let trigger: Trigger
        public let perform: () -> Void
        /// Keep the bar open afterwards (e.g. switching into a mode).
        public var keepsOpen = false
        /// Ask for the same keys a second time before running (quitting, force quitting...).
        public var confirm = false

        public init(_ title: String, _ trigger: Trigger = .primary, keepsOpen: Bool = false, confirm: Bool = false,
                    perform: @escaping () -> Void) {
            self.title = title
            self.trigger = trigger
            self.keepsOpen = keepsOpen
            self.confirm = confirm
            self.perform = perform
        }

        public var keys: [String] {
            switch trigger {
            case .primary: return ["↩"]
            case .command: return ["⌘", "↩"]
            case .option: return ["⌥", "↩"]
            case .shift: return ["⇧", "↩"]
            }
        }
    }

    public let id: String
    public var title: String
    public var subtitle: String?
    public var icon: Icon
    public var kind: String
    public var style: Style = .standard
    public var section: String? = nil
    /// Extra lines for `.detail` rows.
    public var detail: String? = nil
    public var actions: [Action]
    public var titleMatches: [Int] = []
    public var score: Double = 0
    /// Dangerous actions (restart, shut down) need a second Return.
    public var needsConfirmation = false
    /// Whether choosing this teaches the ranker (answers and web searches don't).
    public var learns = true

    public init(id: String, title: String, subtitle: String? = nil, icon: Icon, kind: String,
                style: Style = .standard, actions: [Action]) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.kind = kind
        self.style = style
        self.actions = actions
    }

    public func action(for trigger: Action.Trigger) -> Action? {
        actions.first { $0.trigger == trigger }
    }
}

extension SearchItem {
    /// Standard open + reveal actions for anything on disk.
    static func fileActions(_ url: URL, openTitle: String = "Open") -> [Action] {
        [
            Action(openTitle) { NSWorkspace.shared.open(url) },
            Action("Show in Finder", .command) { NSWorkspace.shared.activateFileViewerSelecting([url]) },
            Action("Copy Path", .option) {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(url.path, forType: .string)
            },
        ]
    }
}
