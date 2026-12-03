import AppKit
import UltimaCore

/// File and folder search backed by the Spotlight index (instant, no permissions needed for your home folder).
/// Runs after the in-memory results are already on screen, so typing never waits on it.
final class FileSearch: NSObject {
    struct Hit {
        let url: URL
        let name: String
        let isFolder: Bool
        let lastUsed: Date?
    }

    private var query: NSMetadataQuery?
    private var pending: DispatchWorkItem?
    private var generation = 0
    private var observers: [NSObjectProtocol] = []

    /// Debounced search. `completion` is called on the main thread, only for the latest query.
    func search(_ text: String, completion: @escaping ([Hit]) -> Void) {
        cancel()
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 2 else { completion([]); return }

        generation += 1
        let gen = generation
        let work = DispatchWorkItem { [weak self] in
            guard let self, gen == self.generation else { return }
            let tokens = trimmed.split(separator: " ").map(String.init)
            let parts = tokens.map { NSPredicate(format: "%K LIKE[cd] %@", NSMetadataItemFSNameKey, "*\(Self.escape($0))*") }
            // NSMetadataQuery rejects a compound predicate with only one part.
            let predicate = parts.count == 1 ? parts[0] : NSCompoundPredicate(andPredicateWithSubpredicates: parts)
            self.start(predicate, limit: 40, gen: gen, completion: completion)
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06, execute: work)
    }

    /// Documents you opened in the last few days, newest first.
    func recents(completion: @escaping ([Hit]) -> Void) {
        cancel()
        generation += 1
        let since = Date().addingTimeInterval(-4 * 86_400)
        let predicate = NSPredicate(format: "kMDItemLastUsedDate >= %@ AND kMDItemContentTypeTree != 'com.apple.application-bundle' AND kMDItemContentTypeTree != 'public.folder'", since as NSDate)
        start(predicate, limit: 6, gen: generation, completion: completion)
    }

    func cancel() {
        pending?.cancel()
        pending = nil
        stopQuery()
    }

    private func start(_ predicate: NSPredicate, limit: Int, gen: Int, completion: @escaping ([Hit]) -> Void) {
        stopQuery()
        let q = NSMetadataQuery()
        q.predicate = predicate
        q.searchScopes = [NSMetadataQueryUserHomeScope]
        q.sortDescriptors = [NSSortDescriptor(key: "kMDItemLastUsedDate", ascending: false)]
        q.notificationBatchingInterval = 0.05

        let finish: (Notification) -> Void = { [weak self, weak q] _ in
            guard let self, let q, gen == self.generation else { return }
            q.disableUpdates()
            var hits: [Hit] = []
            let count = min(q.resultCount, 300)
            for i in 0..<count {
                guard hits.count < limit, let item = q.result(at: i) as? NSMetadataItem,
                      let path = item.value(forAttribute: NSMetadataItemPathKey) as? String,
                      Self.isUseful(path) else { continue }
                let types = item.value(forAttribute: "kMDItemContentTypeTree") as? [String] ?? []
                hits.append(Hit(url: URL(fileURLWithPath: path),
                                name: (item.value(forAttribute: NSMetadataItemFSNameKey) as? String) ?? (path as NSString).lastPathComponent,
                                isFolder: types.contains("public.folder"),
                                lastUsed: item.value(forAttribute: "kMDItemLastUsedDate") as? Date))
            }
            self.stopQuery()
            completion(hits)
        }
        observers.append(NotificationCenter.default.addObserver(forName: .NSMetadataQueryDidFinishGathering, object: q, queue: .main, using: finish))
        query = q
        q.start()
    }

    private func stopQuery() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        query?.stop()
        query = nil
    }

    /// Hide noise: app bundles (shown separately), caches, hidden and library files.
    static func isUseful(_ path: String) -> Bool {
        if path.hasSuffix(".app") || path.contains(".app/") { return false }
        if path.contains("/Library/") || path.contains("/.") { return false }
        if path.contains("/node_modules/") || path.contains("/DerivedData/") || path.contains("/.build/") { return false }
        return true
    }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "*", with: "\\*")
            .replacingOccurrences(of: "?", with: "\\?")
    }
}
