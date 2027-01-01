import AppKit
import UltimaCore
import SystemKit

/// Renaming, moving, copying and tidying files by voice. Nothing is ever overwritten or deleted outright
/// (only moved to the Trash, after asking), the last change can be undone, and "Photos Taken" is never touched.
/// Runs on its own queue: searching and macOS's folder permission prompts can take a moment.
final class FileWork {
    static let names: Set<String> = ["new_folder", "rename_file", "move_file", "copy_file", "trash_file", "show_file", "list_folder", "find_file", "undo_files"]
    private let queue = DispatchQueue(label: "ultima.filework", qos: .userInitiated)
    private let home = FileManager.default.homeDirectoryForCurrentUser.path
    private let fm = FileManager.default
    private var undo: [(what: String, run: () throws -> Void)] = []
    private struct Oops: Error { let say: String }

    func run(_ a: AssistantAction, done: @escaping (Executor.Outcome) -> Void) {
        queue.async {
            var o: Executor.Outcome
            do { o = try self.carryOut(a) }
            catch let e as Oops { o = .init(say: e.say, failed: true) }
            catch { o = .init(say: Self.explain(error), failed: true) }
            DispatchQueue.main.async { done(o) }
        }
    }

    /// Finds the file first, so the question can name exactly what will go.
    func trashQuestion(_ a: AssistantAction, done: @escaping (Result<(question: String, action: AssistantAction), Brain.BrainError>) -> Void) {
        queue.async {
            let r: Result<(question: String, action: AssistantAction), Brain.BrainError>
            do {
                let url = try self.item(a)
                try self.allow(url, changing: true)
                let inside = url.deletingLastPathComponent().lastPathComponent
                r = .success(("Move “\(url.lastPathComponent)” from \(inside) to the Trash?", AssistantAction("trash_file", ["path": url.path])))
            } catch let e as Oops { r = .failure(.init(e.say, tryApple: false)) }
            catch { r = .failure(.init(Self.explain(error), tryApple: false)) }
            DispatchQueue.main.async { done(r) }
        }
    }

    private func carryOut(_ a: AssistantAction) throws -> Executor.Outcome {
        switch a.name {
        case "new_folder":
            guard let name = FileRules.newName(a["name"] ?? "", keepingExtensionOf: "") else { throw Oops(say: "What should I call the folder?") }
            let url = try folder(a["folder"] ?? "desktop").appendingPathComponent(name)
            try allow(url, changing: true)
            try free(url)
            try fm.createDirectory(at: url, withIntermediateDirectories: false)
            remember("New folder removed") { [fm] in try fm.trashItem(at: url, resultingItemURL: nil) }
            return .init(chip: "Made \(name)")
        case "rename_file":
            let from = try item(a)
            guard let name = FileRules.newName(a["new_name"] ?? "", keepingExtensionOf: from.lastPathComponent) else { throw Oops(say: "What should the new name be?") }
            let to = from.deletingLastPathComponent().appendingPathComponent(name)
            try change(from, to, copy: false)
            return .init(chip: "Renamed to \(name)")
        case "move_file", "copy_file":
            let from = try item(a)
            let copy = a.name == "copy_file"
            let dest = try folder(a["to"] ?? "")
            guard !(dest.path + "/").hasPrefix(from.path + "/") else { throw Oops(say: "I can't put a folder inside itself.") }
            try change(from, dest.appendingPathComponent(from.lastPathComponent), copy: copy)
            return .init(chip: "\(copy ? "Copied" : "Moved") to \(dest.lastPathComponent)", say: a["say"])
        case "trash_file":
            let url = try item(a)
            try allow(url, changing: true)
            var now: NSURL?
            try fm.trashItem(at: url, resultingItemURL: &now)
            if let back = now as URL? { remember("Back where it was") { [fm] in try fm.moveItem(at: back, to: url) } }
            return .init(chip: "\(url.lastPathComponent) in Trash")
        case "show_file":
            let url = try item(a)
            DispatchQueue.main.async { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            return .init(chip: "Showing \(url.lastPathComponent)")
        case "find_file":
            let url = try item(a, openOnly: true)
            DispatchQueue.main.async { NSWorkspace.shared.open(url) }
            return .init(chip: "Opened \(url.lastPathComponent)")
        case "list_folder":
            let dir = try folder(a["folder"] ?? "downloads")
            let items = try contents(dir)
            guard !items.isEmpty else { return .init(say: "\(dir.lastPathComponent) is empty.") }
            let first = items.prefix(5).map { ($0.lastPathComponent as NSString).deletingPathExtension }.joined(separator: ", ")
            return .init(say: "\(dir.lastPathComponent) has \(items.count) item\(items.count == 1 ? "" : "s"). \(items.count > 5 ? "Newest: " : "")\(first).")
        case "undo_files":
            guard let last = undo.popLast() else { throw Oops(say: "There's nothing to undo.") }
            try last.run()
            return .init(chip: last.what)
        default: throw Oops(say: "I can't do that yet.")
        }
    }

    private func remember(_ what: String, _ run: @escaping () throws -> Void) {
        undo.append((what, run))
        if undo.count > 10 { undo.removeFirst() }
    }

    private func change(_ from: URL, _ to: URL, copy: Bool) throws {
        try allow(from, changing: !copy)
        try allow(to, changing: true)
        guard from.path != to.path else { throw Oops(say: "It's already there.") }
        // Changing only capitals ("cv" → "CV") points at the same file on a Mac.
        if from.path.lowercased() != to.path.lowercased() { try free(to) }
        if copy {
            try fm.copyItem(at: from, to: to)
            remember("Copy removed") { [fm] in try fm.trashItem(at: to, resultingItemURL: nil) }
        } else {
            try fm.moveItem(at: from, to: to)
            remember("Back where it was") { [fm] in try fm.moveItem(at: to, to: from) }
        }
    }

    private func free(_ url: URL) throws {
        if fm.fileExists(atPath: url.path) { throw Oops(say: "There's already something called \(url.lastPathComponent) there, so I left it alone.") }
    }

    private func allow(_ url: URL, changing: Bool) throws {
        for path in [url.path, url.resolvingSymlinksInPath().path] {
            if let why = FileRules.problem(path, home: home, changing: changing) { throw Oops(say: why) }
        }
        // Moving, copying or trashing a folder takes everything inside with it.
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue, url.pathExtension != "app" else { return }
        guard let walk = fm.enumerator(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: []) else { return }
        var n = 0
        for case let u as URL in walk {
            n += 1
            if ScreenSafety.isProtected(u.lastPathComponent) { throw Oops(say: "Your Photos Taken folder is inside that, so I'm leaving it alone.") }
            if n > 60_000 { throw Oops(say: "That folder is too big for me to check safely. Move it in Finder instead.") }
        }
    }

    // MARK: Finding things

    private func contents(_ dir: URL) throws -> [URL] {
        try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey, .addedToDirectoryDateKey], options: [.skipsHiddenFiles])
            .filter { !ScreenSafety.isProtected($0.lastPathComponent) }
            .map { ($0, Self.date($0)) }.sorted { $0.1 > $1.1 }.map(\.0)
    }

    private static func date(_ u: URL) -> Date {
        let v = try? u.resourceValues(forKeys: [.addedToDirectoryDateKey, .contentModificationDateKey])
        return v?.addedToDirectoryDate ?? v?.contentModificationDate ?? .distantPast
    }

    func folder(_ spoken: String) throws -> URL {
        let s = spoken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { throw Oops(say: "Which folder?") }
        var key = s.lowercased()
        for w in ["my ", "the "] where key.hasPrefix(w) { key.removeFirst(w.count) }
        for w in [" folder"] where key.hasSuffix(w) { key.removeLast(w.count) }
        let known = ["desktop": "Desktop", "documents": "Documents", "downloads": "Downloads", "pictures": "Pictures", "movies": "Movies", "music": "Music"]
        var url: URL
        if let k = known[key] { url = URL(fileURLWithPath: home + "/" + k) }
        else if key == "home" { url = URL(fileURLWithPath: home) }
        else if s.hasPrefix("/") || s.hasPrefix("~") { url = URL(fileURLWithPath: (s as NSString).expandingTildeInPath) }
        else {
            // "Documents/School", or a folder anywhere by name.
            let parts = s.split(separator: "/").map(String.init)
            if let k = known[parts[0].lowercased()], parts.count > 1 { url = URL(fileURLWithPath: ([home, k] + parts.dropFirst()).joined(separator: "/")) }
            else { url = try pick(try search(key, foldersOnly: true), called: s) }
        }
        try allowReading(url)
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { throw Oops(say: "I couldn't find a folder called \(s).") }
        return url
    }

    private func allowReading(_ url: URL) throws {
        for path in [url.path, url.resolvingSymlinksInPath().path] {
            if let why = FileRules.problem(path, home: home, changing: false) { throw Oops(say: why) }
        }
    }

    private func item(_ a: AssistantAction, openOnly: Bool = false) throws -> URL {
        if let p = a["path"] { return URL(fileURLWithPath: p) }
        let name = a["name"] ?? ""
        guard !name.isEmpty else { throw Oops(say: "Which file?") }
        let url: URL
        if name.hasPrefix("/") || name.hasPrefix("~") { url = URL(fileURLWithPath: (name as NSString).expandingTildeInPath) }
        else if let f = a["folder"] {
            let items = try contents(try folder(f))
            if ["latest", "newest", "last", "most recent"].contains(where: { name.lowercased().hasPrefix($0) }) {
                guard let n = items.first else { throw Oops(say: "That folder is empty.") }
                url = n
            } else {
                let hits = FileRules.matches(name, in: items.map(\.lastPathComponent))
                let found = items.filter { hits.contains($0.lastPathComponent) }
                url = openOnly ? (found.first ?? URL(fileURLWithPath: "/")) : try pick(found, called: name)
                if found.isEmpty { throw Oops(say: "I couldn't find \(name) there.") }
            }
        } else {
            let found = try search(name, foldersOnly: false)
            url = openOnly && !found.isEmpty ? found[0] : try pick(found, called: name)
        }
        try allowReading(url)
        guard fm.fileExists(atPath: url.path) else { throw Oops(say: "I couldn't find \(name).") }
        return url
    }

    /// One clear match, or ask which. Changing the wrong file is worse than asking.
    private func pick(_ found: [URL], called name: String) throws -> URL {
        guard let first = found.first else { throw Oops(say: "I couldn't find anything called \(name).") }
        guard found.count > 1 else { return first }
        let places = Set(found.prefix(4).map { $0.deletingLastPathComponent().lastPathComponent }).sorted()
        throw Oops(say: places.count > 1 ? "I found \(found.count) matches for \(name), in \(places.joined(separator: " and ")). Which folder?"
                                         : "I found \(found.count) matches for \(name): \(found.prefix(3).map(\.lastPathComponent).joined(separator: ", ")). Which one?")
    }

    private func search(_ name: String, foldersOnly: Bool) throws -> [URL] {
        guard !ScreenSafety.isProtected(name) else { throw Oops(say: "That's your Photos Taken folder, so I'm staying out of it.") }
        let out = Shell.output("/usr/bin/mdfind", ["-onlyin", home, "-name", name]) ?? ""
        var urls = out.split(separator: "\n").map(String.init).filter {
            !ScreenSafety.isProtected($0) && !$0.contains("/Library/") && !$0.contains("/.") && !$0.contains("/node_modules/") && !$0.contains(".app/")
        }.map { URL(fileURLWithPath: $0) }
        if foldersOnly { urls = urls.filter { $0.hasDirectoryPath || (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true } }
        let hits = Set(FileRules.matches(name, in: urls.map(\.lastPathComponent)))
        let best = urls.filter { hits.contains($0.lastPathComponent) }
        return (best.isEmpty ? urls : best).map { ($0, Self.date($0)) }.sorted { $0.1 > $1.1 }.map(\.0)
    }

    private static func explain(_ e: Error) -> String {
        let n = e as NSError
        if n.code == NSFileReadNoPermissionError || n.code == NSFileWriteNoPermissionError || n.code == 1 || n.code == 257 { return "macOS won't let me into that folder. You can allow Ultima in System Settings, Privacy and Security, Files and Folders." }
        return "That didn't work: \(n.localizedDescription)"
    }
}
