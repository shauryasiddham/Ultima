import AppKit
import UltimaCore
import SystemKit

/// Reminders and routines, kept on this Mac (reminders.json). Checked every few seconds and right after waking,
/// so one that came due while the Mac slept appears as soon as it's back.
public final class Reminders: ObservableObject {
    @Published public private(set) var list: [Reminder] = []
    var onDue: (Reminder) -> Void = { _ in }
    /// False for test launches, so they neither change nor fire your real ones.
    var keeps = true { didSet { if !keeps { list = [] } } }
    private let url = AppPaths.file("reminders.json")
    private var timer: Timer?

    init() {
        if let d = try? Data(contentsOf: url), let l = try? JSONDecoder().decode([Reminder].self, from: d) { list = l }
    }

    func start() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 5, repeats: true) { [weak self] _ in self?.check() }
        t.tolerance = 2
        RunLoop.main.add(t, forMode: .common)
        timer = t
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self?.check() }
        }
    }

    private func check() {
        let now = Date()
        guard list.contains(where: { !$0.paused && ($0.next ?? .distantFuture) <= now }) else { return }
        var l = list
        let due = Reminder.takeDue(&l, now: now)
        list = l
        save()
        due.forEach(onDue)
    }

    func add(_ r: Reminder) {
        start()
        list = (list + [r]).sorted { ($0.next ?? .distantFuture) < ($1.next ?? .distantFuture) }
        save()
    }

    public func remove(_ id: UUID) {
        list.removeAll { $0.id == id }
        save()
    }

    public func setPaused(_ id: UUID, _ paused: Bool) {
        guard let i = list.firstIndex(where: { $0.id == id }) else { return }
        list[i].paused = paused
        // Don't catch up on everything missed while it was paused.
        if !paused { list[i].next = list[i].schedule.next(after: Date()) ?? list[i].next }
        save()
    }

    /// The ones matching some words, or all of them.
    func matching(_ words: String) -> [Reminder] {
        let w = words.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if ["", "all", "everything", "all of them"].contains(w) { return list }
        let parts = w.split(separator: " ").filter { $0.count > 2 }
        let scored = list.map { r in (r, parts.filter { r.text.lowercased().contains($0) }.count) }
        let best = scored.map(\.1).max() ?? 0
        return best == 0 ? [] : scored.filter { $0.1 == best }.map(\.0)
    }

    private func save() {
        guard keeps, let d = try? JSONEncoder().encode(list) else { return }
        try? d.write(to: url, options: .atomic)
    }
}
