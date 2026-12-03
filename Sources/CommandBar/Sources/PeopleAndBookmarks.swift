import AppKit
import Contacts

/// Contacts and browser bookmarks, loaded in the background and cached in memory.
final class PeopleAndBookmarks {
    struct Person {
        let id: String
        let name: String
        let organization: String
        let emails: [String]
        let phones: [String]
    }

    struct Bookmark: Hashable {
        let title: String
        let url: URL
        let browser: String
        let browserBundleID: String
    }

    private(set) var people: [Person] = []
    private(set) var bookmarks: [Bookmark] = []
    var onChange: (() -> Void)?
    private var lastLoad = Date.distantPast
    private var loading = false
    private let queue = DispatchQueue(label: "ultima.people", qos: .utility)

    func refreshIfStale(maxAge: TimeInterval = 300) {
        guard !loading, Date().timeIntervalSince(lastLoad) > maxAge else { return }
        loading = true
        queue.async { [weak self] in
            let people = Self.loadPeople()
            let bookmarks = Self.loadBookmarks()
            DispatchQueue.main.async {
                guard let self else { return }
                self.loading = false
                self.lastLoad = Date()
                let changed = people.count != self.people.count || bookmarks != self.bookmarks
                self.people = people
                self.bookmarks = bookmarks
                if changed { self.onChange?() }
            }
        }
    }

    func forceRefresh() {
        lastLoad = .distantPast
        refreshIfStale()
    }

    // MARK: Contacts (only if you've allowed access; never asks from here)

    static func loadPeople() -> [Person] {
        guard CNContactStore.authorizationStatus(for: .contacts) == .authorized else { return [] }
        let keys: [CNKeyDescriptor] = [
            CNContactGivenNameKey, CNContactFamilyNameKey, CNContactOrganizationNameKey,
            CNContactEmailAddressesKey, CNContactPhoneNumbersKey, CNContactIdentifierKey,
        ] as [CNKeyDescriptor]
        var out: [Person] = []
        let request = CNContactFetchRequest(keysToFetch: keys)
        try? CNContactStore().enumerateContacts(with: request) { c, _ in
            let name = [c.givenName, c.familyName].filter { !$0.isEmpty }.joined(separator: " ")
            let display = name.isEmpty ? c.organizationName : name
            guard !display.isEmpty else { return }
            out.append(Person(id: c.identifier, name: display, organization: c.organizationName,
                              emails: c.emailAddresses.map { $0.value as String },
                              phones: c.phoneNumbers.map { $0.value.stringValue }))
        }
        return out
    }

    // MARK: Bookmarks

    static let chromiumBrowsers: [(name: String, folder: String, bundleID: String)] = [
        ("Chrome", "Google/Chrome", "com.google.Chrome"),
        ("Brave", "BraveSoftware/Brave-Browser", "com.brave.Browser"),
        ("Edge", "Microsoft Edge", "com.microsoft.edgemac"),
        ("Vivaldi", "Vivaldi", "com.vivaldi.Vivaldi"),
    ]

    static func loadBookmarks() -> [Bookmark] {
        var out: [Bookmark] = []
        let support = NSHomeDirectory() + "/Library/Application Support/"
        let fm = FileManager.default
        for b in chromiumBrowsers {
            let base = support + b.folder
            guard let profiles = try? fm.contentsOfDirectory(atPath: base) else { continue }
            for profile in profiles where profile == "Default" || profile.hasPrefix("Profile ") {
                let file = base + "/" + profile + "/Bookmarks"
                guard let data = fm.contents(atPath: file),
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let roots = json["roots"] as? [String: Any] else { continue }
                for root in roots.values { walkChromium(root, browser: b.name, bundleID: b.bundleID, into: &out) }
            }
        }
        // Safari keeps bookmarks in a protected folder; this only works with Full Disk Access.
        if let data = fm.contents(atPath: NSHomeDirectory() + "/Library/Safari/Bookmarks.plist"),
           let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) {
            walkSafari(plist, into: &out)
        }
        var seen = Set<String>()
        return out.filter { seen.insert($0.url.absoluteString).inserted }
    }

    private static func walkChromium(_ node: Any, browser: String, bundleID: String, into out: inout [Bookmark]) {
        guard let dict = node as? [String: Any] else { return }
        if dict["type"] as? String == "url", let s = dict["url"] as? String, let url = URL(string: s) {
            let title = (dict["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? url.host ?? s
            out.append(Bookmark(title: title, url: url, browser: browser, browserBundleID: bundleID))
        }
        (dict["children"] as? [Any])?.forEach { walkChromium($0, browser: browser, bundleID: bundleID, into: &out) }
    }

    private static func walkSafari(_ node: Any, into out: inout [Bookmark]) {
        guard let dict = node as? [String: Any] else { return }
        if dict["WebBookmarkType"] as? String == "WebBookmarkTypeLeaf",
           let s = dict["URLString"] as? String, let url = URL(string: s) {
            let title = ((dict["URIDictionary"] as? [String: Any])?["title"] as? String) ?? url.host ?? s
            out.append(Bookmark(title: title, url: url, browser: "Safari", browserBundleID: "com.apple.Safari"))
        }
        (dict["Children"] as? [Any])?.forEach { walkSafari($0, into: &out) }
    }
}
