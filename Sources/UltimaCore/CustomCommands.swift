import Foundation

/// A command you define in plain language, one step per line:
///
///     open Slack
///     open https://calendar.google.com
///     quit Music
///     wait 2
///     dark mode on
///
/// Steps are parsed into `Step`s; anything unrecognised is reported back so you can fix it.
public struct CustomCommand: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var script: String

    public init(id: UUID = UUID(), name: String, script: String) {
        self.id = id
        self.name = name
        self.script = script
    }

    public var parsed: [Result<Step, StepError>] {
        script.split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
            .map(Step.parse)
    }

    public var problems: [StepError] {
        parsed.compactMap { if case .failure(let e) = $0 { return e } else { return nil } }
    }
}

public struct StepError: Error, Equatable, Sendable {
    public let line: String
    public let message: String
}

public enum ToggleState: String, Codable, Sendable { case on, off, toggle }

public enum Step: Equatable, Sendable {
    case openApp(String)
    case openURL(URL)
    case openPath(String)
    case quitApp(String)
    case hideApp(String)
    case wait(Double)
    case darkMode(ToggleState)
    case wifi(ToggleState)
    case bluetooth(ToggleState)
    case mute(ToggleState)
    case lock
    case sleep
    case copy(String)
    case webSearch(String)
    case shell(String)

    /// Plain-language step parser. Case-insensitive verbs, forgiving about filler words.
    public static func parse(_ line: String) -> Result<Step, StepError> {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        let lower = trimmed.lowercased()
        func rest(after count: Int) -> String {
            String(trimmed.dropFirst(count)).trimmingCharacters(in: .whitespaces)
        }
        func fail(_ m: String) -> Result<Step, StepError> { .failure(StepError(line: trimmed, message: m)) }

        if lower == "lock" || lower == "lock screen" { return .success(.lock) }
        if lower == "sleep" || lower == "go to sleep" { return .success(.sleep) }

        if lower.hasPrefix("wait ") || lower.hasPrefix("pause ") {
            let numberText = rest(after: lower.hasPrefix("wait ") ? 5 : 6)
                .replacingOccurrences(of: "seconds", with: "").replacingOccurrences(of: "second", with: "")
                .replacingOccurrences(of: "s", with: "").trimmingCharacters(in: .whitespaces)
            guard let n = Double(numberText), n >= 0, n <= 60 else { return fail("Use “wait 2” (0–60 seconds).") }
            return .success(.wait(n))
        }
        if lower.hasPrefix("quit ") || lower.hasPrefix("close ") {
            let name = rest(after: lower.hasPrefix("quit ") ? 5 : 6)
            return name.isEmpty ? fail("Which app should be quit?") : .success(.quitApp(name))
        }
        if lower.hasPrefix("hide ") {
            let name = rest(after: 5)
            return name.isEmpty ? fail("Which app should be hidden?") : .success(.hideApp(name))
        }
        if lower.hasPrefix("copy ") { return .success(.copy(rest(after: 5))) }
        if lower.hasPrefix("search ") || lower.hasPrefix("google ") {
            var q = rest(after: 7)
            for filler in ["the web for ", "web for ", "for "] where q.lowercased().hasPrefix(filler) {
                q = String(q.dropFirst(filler.count))
                break
            }
            return q.isEmpty ? fail("Search for what?") : .success(.webSearch(q))
        }
        if lower.hasPrefix("run ") || lower.hasPrefix("shell ") {
            let cmd = rest(after: lower.hasPrefix("run ") ? 4 : 6)
            return cmd.isEmpty ? fail("Run what?") : .success(.shell(cmd))
        }
        if lower.hasPrefix("open ") || lower.hasPrefix("launch ") || lower.hasPrefix("start ") {
            let target = rest(after: lower.hasPrefix("open ") ? 5 : lower.hasPrefix("launch ") ? 7 : 6)
            if target.isEmpty { return fail("Open what?") }
            if let url = URL(string: target), let scheme = url.scheme?.lowercased(), ["http", "https", "mailto", "x-apple.systempreferences", "file"].contains(scheme) || target.contains("://") {
                return .success(.openURL(url))
            }
            if looksLikeDomain(target), let url = URL(string: "https://" + target) { return .success(.openURL(url)) }
            if target.hasPrefix("/") || target.hasPrefix("~") { return .success(.openPath(target)) }
            return .success(.openApp(target))
        }
        // Toggles (checked last so "open Wi-Fi settings" stays an open step): "dark mode on", "turn off wifi", "toggle bluetooth", "mute", "unmute"
        let toggleTargets: [(names: [String], make: (ToggleState) -> Step)] = [
            (["dark mode", "darkmode"], { .darkMode($0) }),
            (["wifi", "wi-fi"], { .wifi($0) }),
            (["bluetooth"], { .bluetooth($0) }),
            (["sound", "volume", "audio"], { .mute($0 == .on ? .off : $0 == .off ? .on : .toggle) }),
        ]
        if lower == "mute" { return .success(.mute(.on)) }
        if lower == "unmute" { return .success(.mute(.off)) }
        for target in toggleTargets {
            for name in target.names where lower.contains(name) {
                let state: ToggleState
                if lower.contains(" on") || lower.hasPrefix("on ") || lower.hasPrefix("enable") { state = .on }
                else if lower.contains(" off") || lower.hasPrefix("off ") || lower.hasPrefix("disable") { state = .off }
                else { state = .toggle }
                return .success(target.make(state))
            }
        }

        return fail("Start the line with open, quit, hide, wait, copy, search, run, lock, sleep, or a toggle like “dark mode on”.")
    }

    static func looksLikeDomain(_ s: String) -> Bool {
        guard !s.contains(" "), let dot = s.lastIndex(of: "."), dot != s.startIndex else { return false }
        let tld = s[s.index(after: dot)...].prefix { $0 != "/" }
        return tld.count >= 2 && tld.allSatisfy(\.isLetter)
    }
}

/// Text you reuse. `{date}`, `{time}` and `{clipboard}` are filled in when pasted.
public struct Snippet: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var keyword: String
    public var text: String

    public init(id: UUID = UUID(), name: String, keyword: String = "", text: String) {
        self.id = id
        self.name = name
        self.keyword = keyword
        self.text = text
    }

    public func expanded(now: Date = Date(), clipboard: String? = nil, locale: Locale = .current) -> String {
        var out = text
        if out.contains("{date}") {
            out = out.replacingOccurrences(of: "{date}", with: now.formatted(Date.FormatStyle(date: .long, time: .omitted).locale(locale)))
        }
        if out.contains("{time}") {
            out = out.replacingOccurrences(of: "{time}", with: now.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(locale)))
        }
        if out.contains("{clipboard}") {
            out = out.replacingOccurrences(of: "{clipboard}", with: clipboard ?? "")
        }
        return out
    }
}

/// Simple JSON-file persistence for a list of Codable values (snippets, commands, clipboard history).
public final class ListStore<T: Codable & Identifiable> {
    public private(set) var items: [T]
    private let url: URL?
    private let queue = DispatchQueue(label: "ultima.liststore", qos: .utility)
    public var onChange: (() -> Void)?

    public init(fileURL: URL?, defaults: [T] = []) {
        url = fileURL
        if let url = fileURL, let data = try? Data(contentsOf: url), let decoded = try? JSONDecoder().decode([T].self, from: data) {
            items = decoded
        } else {
            items = defaults
        }
    }

    public func replaceAll(_ new: [T]) {
        items = new
        persist()
    }

    public func upsert(_ item: T) {
        if let i = items.firstIndex(where: { $0.id == item.id }) { items[i] = item } else { items.append(item) }
        persist()
    }

    public func remove(id: T.ID) {
        items.removeAll { $0.id == id }
        persist()
    }

    private func persist() {
        onChange?()
        guard let url else { return }
        let snapshot = items
        queue.async {
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: [.atomic])
        }
    }
}
