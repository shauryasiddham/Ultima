import XCTest
@testable import UltimaCore

final class ScreenControlTests: XCTestCase {
    private func place(_ app: String = "Safari", _ id: String = "com.apple.Safari", window: String = "", target: String = "", kind: String = "button", typed: String = "") -> ScreenPlace {
        ScreenPlace(app: app, bundleID: id, window: window, target: target, targetKind: kind, typed: typed)
    }
    private func asks(_ v: ScreenSafety.Verdict) -> Bool { if case .ask = v { return true }; return false }
    private func never(_ v: ScreenSafety.Verdict) -> Bool { if case .never = v { return true }; return false }

    func testReadsSteps() {
        let r = ScreenReply.decode("Sure!\n```json\n{\"say\":\"Typing\",\"steps\":[{\"do\":\"click\",\"id\":12},{\"do\":\"type\",\"text\":\"hi\"}],\"done\":false}\n```")
        XCTAssertEqual(r?.say, "Typing")
        XCTAssertEqual(r?.steps, [ScreenStep("click", ["id": "12"]), ScreenStep("type", ["text": "hi"])])
        XCTAssertEqual(r?.steps.first?.id, 12)
        XCTAssertEqual(ScreenReply.decode("{\"done\":true}")?.done, true)
        XCTAssertNil(ScreenReply.decode("I can't see that"))
    }

    func testDescribesScreen() {
        let t = ScreenText.describe(app: "Notes", window: "All", elements: [
            ScreenElement(id: 1, kind: "button", label: "New\nNote", enabled: false),
            ScreenElement(id: nil, kind: "text", label: "Hello"), ScreenElement(id: nil, kind: "text", label: "Hello"),
            ScreenElement(id: 2, kind: "field", label: "Search", value: "cats", focused: true)])
        XCTAssertEqual(t, "App: Notes\nWindow: All\n[1] button \"New Note\" (off)\n- Hello\n[2] field \"Search\" = \"cats\" (typing here)\n")
    }

    func testRiskyButtonsAsk() {
        for l in ["Send", "Delete", "Buy Now", "Place Order", "Move to Trash", "Log Out", "Don’t Save", "Post", "Pay £20", "Confirm purchase"] {
            XCTAssertTrue(asks(ScreenSafety.check(ScreenStep("click"), at: place(target: l))), l)
        }
        for l in ["New Document", "Back", "Search", "3 posts", "Settings", "Bookmarks", "Reply", "Play", "Save"] {
            XCTAssertEqual(ScreenSafety.check(ScreenStep("click"), at: place(target: l)), .go, l)
        }
        XCTAssertTrue(asks(ScreenSafety.check(ScreenStep("menu", ["path": "File > Move to Trash"]), at: place())))
        XCTAssertEqual(ScreenSafety.check(ScreenStep("menu", ["path": "File > New Window"]), at: place()), .go)
        // The AI can always be more careful, never less.
        XCTAssertTrue(asks(ScreenSafety.check(ScreenStep("click", ["risky": "true"]), at: place(target: "Continue"))))
        XCTAssertTrue(asks(ScreenSafety.check(ScreenStep("click", ["risky": "false"]), at: place(target: "Send"))))
        // A conversation row that happens to say "send" isn't a button.
        XCTAssertEqual(ScreenSafety.check(ScreenStep("click"), at: place(target: "Mum: send me the file", kind: "row")), .go)
    }

    func testReturnKey() {
        let ret = ScreenStep("key", ["keys": "return"])
        XCTAssertEqual(ScreenSafety.check(ret, at: place(typed: "cats")), .go)
        XCTAssertEqual(ScreenSafety.check(ret, at: place("Messages", "com.apple.MobileSMS", typed: "on my way")), .ask("Send “on my way” in Messages?"))
        XCTAssertTrue(asks(ScreenSafety.check(ret, at: place(window: "WhatsApp", typed: "hi"))))
        XCTAssertTrue(asks(ScreenSafety.check(ret, at: place("Terminal", "com.apple.Terminal"))))
        XCTAssertTrue(asks(ScreenSafety.check(ScreenStep("type", ["text": "ls\n"]), at: place("Terminal", "com.apple.Terminal"))))
        XCTAssertTrue(asks(ScreenSafety.check(ScreenStep("key", ["keys": "cmd+backspace"]), at: place("Finder", "com.apple.finder"))))
    }

    func testNever() {
        XCTAssertTrue(never(ScreenSafety.check(ScreenStep("click"), at: place(target: "Photos Taken", kind: "row"))))
        XCTAssertTrue(never(ScreenSafety.check(ScreenStep("type", ["text": "~/Pictures/photos taken"]), at: place())))
        XCTAssertTrue(never(ScreenSafety.check(ScreenStep("key", ["keys": "down"]), at: place(window: "Photos Taken"))))
        XCTAssertTrue(never(ScreenSafety.check(ScreenStep("type", ["text": "x"]), at: place(kind: "password field"))))
        XCTAssertTrue(never(ScreenSafety.check(ScreenStep("open_url", ["url": "file:///etc"]), at: place())))
    }

    func testPassages() {
        let page = ["Intro", "The tower was designed by Sauvestre.", "It opened in 1889.", "Food and tickets"]
        XCTAssertEqual(ScreenText.passages(page, about: "designed by"), "The tower was designed by Sauvestre.\nIt opened in 1889.\n")
        XCTAssertEqual(ScreenText.passages(page, about: nil, limit: 8), "Intro\n(more not shown)")
    }

    func testKeys() {
        XCTAssertEqual(KeyChord.parse("Cmd + Shift + N"), KeyChord(modifiers: ["cmd", "shift"], key: "n"))
        XCTAssertEqual(KeyChord.parse("enter")?.code, 36)
        XCTAssertEqual(KeyChord.parse("command+,")?.code, 43)
        XCTAssertNil(KeyChord.parse("banana"))
        XCTAssertNil(KeyChord.parse("foo+a"))
    }

    func testFileRules() {
        let h = "/Users/me"
        XCTAssertNil(FileRules.problem("/Users/me/Desktop/a.txt", home: h, changing: true))
        XCTAssertNil(FileRules.problem("/Volumes/USB/a.txt", home: h, changing: true))
        for p in ["/Users/me/Pictures/Photos Taken/a.jpg", "/Users/me/Desktop", "/Users/me/Library/x", "/Users/me/.ssh/id", "/etc/hosts", "/Volumes/USB", "/Users/me",
                  "/Users/me/Desktop/../Library/x", "/Users/meow/a"] {
            XCTAssertNotNil(FileRules.problem(p, home: h, changing: true), p)
        }
        XCTAssertNotNil(FileRules.problem("/Users/me/Pictures/photos taken", home: h, changing: false))
        XCTAssertEqual(FileRules.newName("holiday", keepingExtensionOf: "IMG_1.jpg"), "holiday.jpg")
        XCTAssertEqual(FileRules.newName("holiday.JPG", keepingExtensionOf: "IMG_1.jpg"), "holiday.JPG")
        XCTAssertEqual(FileRules.newName("../a/b", keepingExtensionOf: "x"), "-a-b")
        XCTAssertEqual(FileRules.matches("my essay", in: ["My_Essay.docx", "my essay old.docx"]), ["My_Essay.docx"])
        XCTAssertEqual(FileRules.matches("report", in: ["report a.pdf", "report b.pdf", "x"]).count, 2)
    }

    func testSignInErrorIsNotAnAnswer() {
        let d = "{\"is_error\":true,\"result\":\"Failed to authenticate\"}".data(using: .utf8)!
        XCTAssertNil(AssistantPlan.decode(claudeEnvelope: d))
    }
}
