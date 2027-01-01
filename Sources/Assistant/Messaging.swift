import AppKit
import Contacts
import UltimaCore
import SystemKit

/// Texts through Messages and new emails in the default mail app. Who it goes to and what it says are always
/// shown before a text is sent; emails are only opened, never sent from here.
enum Messaging {
    struct Person { var name: String; var address: String }
    enum Want { case phone, email }

    /// Turns "Mum" into a number or address. Calls back on the main thread; asks for Contacts the first time.
    static func find(_ who: String, _ want: Want, allowPrompts: Bool, done: @escaping (Result<Person, Brain.BrainError>) -> Void) {
        let w = who.trimmingCharacters(in: .whitespacesAndNewlines)
        func fail(_ s: String) { done(.failure(.init(s, tryApple: false))) }
        guard !w.isEmpty else { fail("Who should it go to?"); return }
        if w.contains("@") && !w.contains(" ") { done(.success(Person(name: w, address: w))); return }
        let digits = w.filter { $0.isNumber || $0 == "+" }
        if digits.count >= 5, w.allSatisfy({ $0.isNumber || "+-() .".contains($0) }) { done(.success(Person(name: w, address: digits))); return }

        let look = {
            DispatchQueue.global(qos: .userInitiated).async {
                let keys = [CNContactFormatter.descriptorForRequiredKeys(for: .fullName), CNContactNicknameKey, CNContactPhoneNumbersKey, CNContactEmailAddressesKey] as [Any]
                let all = (try? CNContactStore().unifiedContacts(matching: CNContact.predicateForContacts(matchingName: w), keysToFetch: keys as! [CNKeyDescriptor])) ?? []
                let people: [(Person, Bool)] = all.compactMap { c in
                    let name = CNContactFormatter.string(from: c, style: .fullName) ?? w
                    let exact = [name.lowercased(), c.nickname.lowercased(), c.givenName.lowercased()].contains(w.lowercased())
                    switch want {
                    case .phone:
                        let mobile = c.phoneNumbers.first { [CNLabelPhoneNumberiPhone, CNLabelPhoneNumberMobile].contains($0.label ?? "") } ?? c.phoneNumbers.first
                        if let n = mobile?.value.stringValue { return (Person(name: name, address: n.filter { $0.isNumber || $0 == "+" }), exact) }
                        return (c.emailAddresses.first?.value as String?).map { (Person(name: name, address: $0), exact) }
                    case .email: return (c.emailAddresses.first?.value as String?).map { (Person(name: name, address: $0), exact) }
                    }
                }
                let best = people.contains { $0.1 } ? people.filter(\.1) : people
                DispatchQueue.main.async {
                    if best.isEmpty { fail(all.isEmpty ? "I couldn't find \(w) in your contacts." : "\(w) has no \(want == .phone ? "number" : "email address") saved.") }
                    else if Set(best.map(\.0.address)).count > 1 { fail("I found \(best.prefix(4).map(\.0.name).joined(separator: " and ")). Which one?") }
                    else { done(.success(best[0].0)) }
                }
            }
        }
        if Permission.contacts.isGranted { look(); return }
        guard allowPrompts else { fail("I need your contacts for that."); return }
        if CNContactStore.authorizationStatus(for: .contacts) == .notDetermined {
            CNContactStore().requestAccess(for: .contacts) { ok, _ in DispatchQueue.main.async { ok ? look() : fail("I need your contacts to find \(w). You can also tell me the number.") } }
        } else {
            fail("I need your contacts to find \(w). Allow Ultima in System Settings, Privacy and Security, Contacts.")
        }
    }

    static func send(_ text: String, to p: Person, done: @escaping (Executor.Outcome) -> Void) {
        func q(_ s: String) -> String {
            let e = s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            return "\"" + e.components(separatedBy: .newlines).joined(separator: "\" & linefeed & \"") + "\""
        }
        AppleScript.run("""
        with timeout of 20 seconds
        tell application "Messages"
            set theAccount to first account whose service type is iMessage and enabled is true
            send \(q(text)) to participant \(q(p.address)) of theAccount
        end tell
        end timeout
        """) { error in
            if let error {
                let denied = error.contains("Not authori") || error.contains("not allowed")
                done(.init(say: denied ? "macOS blocked that. Allow Ultima to control Messages in System Settings, Privacy and Security, Automation."
                                       : "Messages couldn't send that. Check that you're signed in to iMessage.", failed: true))
            } else { done(.init(chip: "Sent to \(p.name)")) }
        }
    }

    static func compose(to address: String?, subject: String, body: String) -> Bool {
        var ok = CharacterSet.alphanumerics
        ok.insert(charactersIn: "-._~@")
        func enc(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: ok) ?? "" }
        let s = "mailto:\(enc(address ?? ""))?subject=\(enc(subject))&body=\(enc(body.replacingOccurrences(of: "\n", with: "\r\n")))"
        guard let url = URL(string: s) else { return false }
        return NSWorkspace.shared.open(url)
    }
}
