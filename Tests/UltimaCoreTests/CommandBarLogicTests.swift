import XCTest
@testable import UltimaCore

final class QueryModeTests: XCTestCase {
    func testPrefixes() {
        XCTAssertEqual(QueryMode.parse("clip budget"), .clipboard("budget"))
        XCTAssertEqual(QueryMode.parse("clip "), .clipboard(""))
        XCTAssertEqual(QueryMode.parse("win slack"), .windows("slack"))
        XCTAssertEqual(QueryMode.parse("kill node"), .processes("node"))
        XCTAssertEqual(QueryMode.parse("port 3000"), .ports("3000"))
        XCTAssertEqual(QueryMode.parse("ports"), .ports(""))
        XCTAssertEqual(QueryMode.parse("define serendipity"), .define("serendipity"))
        XCTAssertEqual(QueryMode.parse("@jane"), .contacts("jane"))
        XCTAssertEqual(QueryMode.parse("snip sig"), .snippets("sig"))
    }

    func testBareWordsStayNormalSearch() {
        // "clip" alone could be an app or file; only "clip " (with a space) commits to the mode.
        XCTAssertEqual(QueryMode.parse("clip"), .all)
        XCTAssertEqual(QueryMode.parse("define"), .all)
        XCTAssertEqual(QueryMode.parse("define "), .all)   // nothing to define yet
        XCTAssertEqual(QueryMode.parse("safari"), .all)
        XCTAssertEqual(QueryMode.parse("windows update"), .windows("update"))
        XCTAssertEqual(QueryMode.parse("google chrome"), .all)
    }
}

final class SystemParserTests: XCTestCase {
    func testPS() {
        let out = """
          412   0.0   18432 /usr/libexec/logd
         9001  12.5  524288 /Applications/Google Chrome.app/Contents/MacOS/Google Chrome
        garbage line
        """
        let rows = SystemParsers.processes(fromPS: out)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[1].pid, 9001)
        XCTAssertEqual(rows[1].name, "Google Chrome")
        XCTAssertEqual(rows[1].memoryMB, 512)
        XCTAssertEqual(rows[1].cpu, 12.5)
    }

    func testLsofFields() {
        let out = """
        p501
        cnode
        n*:3000
        n[::]:3000
        p77
        cpostgres
        n127.0.0.1:5432
        n[::1]:5432
        """
        let rows = SystemParsers.ports(fromLsofFields: out)
        XCTAssertEqual(rows, [
            PortRow(port: 3000, pid: 501, process: "node", address: "*"),
            PortRow(port: 5432, pid: 77, process: "postgres", address: "127.0.0.1"),
        ])
    }

    func testMemoryFormat() {
        XCTAssertEqual(SystemParsers.formatMemory(300), "300 MB")
        XCTAssertEqual(SystemParsers.formatMemory(2048), "2.0 GB")
    }
}

final class CustomCommandTests: XCTestCase {
    func testSearchStripsFiller() {
        XCTAssertEqual(try Step.parse("search the web for swift").get(), .webSearch("swift"))
        XCTAssertEqual(try Step.parse("google cats").get(), .webSearch("cats"))
    }

    func step(_ s: String) -> Step? { try? Step.parse(s).get() }

    func testOpen() {
        XCTAssertEqual(step("open Slack"), .openApp("Slack"))
        XCTAssertEqual(step("Launch Visual Studio Code"), .openApp("Visual Studio Code"))
        XCTAssertEqual(step("open https://github.com"), .openURL(URL(string: "https://github.com")!))
        XCTAssertEqual(step("open calendar.google.com"), .openURL(URL(string: "https://calendar.google.com")!))
        XCTAssertEqual(step("open ~/Documents"), .openPath("~/Documents"))
        XCTAssertEqual(step("open Wi-Fi settings"), .openApp("Wi-Fi settings"))
    }

    func testOtherVerbs() {
        XCTAssertEqual(step("quit Music"), .quitApp("Music"))
        XCTAssertEqual(step("hide Mail"), .hideApp("Mail"))
        XCTAssertEqual(step("wait 2"), .wait(2))
        XCTAssertEqual(step("wait 1.5 seconds"), .wait(1.5))
        XCTAssertEqual(step("lock"), .lock)
        XCTAssertEqual(step("copy hello there"), .copy("hello there"))
        XCTAssertEqual(step("search swift concurrency"), .webSearch("swift concurrency"))
        XCTAssertEqual(step("run say hi"), .shell("say hi"))
    }

    func testToggles() {
        XCTAssertEqual(step("dark mode on"), .darkMode(.on))
        XCTAssertEqual(step("turn off wifi"), .wifi(.off))
        XCTAssertEqual(step("toggle bluetooth"), .bluetooth(.toggle))
        XCTAssertEqual(step("mute"), .mute(.on))
        XCTAssertEqual(step("unmute"), .mute(.off))
    }

    func testProblemsAreReported() {
        let cmd = CustomCommand(name: "Work", script: "open Slack\n# a comment\nfly to the moon\nwait forever\n")
        XCTAssertEqual(cmd.parsed.count, 3)
        XCTAssertEqual(cmd.problems.map(\.line), ["fly to the moon", "wait forever"])
    }
}

final class SnippetTests: XCTestCase {
    func testPlaceholders() {
        let s = Snippet(name: "Sig", text: "Hi, pasted: {clipboard}")
        XCTAssertEqual(s.expanded(clipboard: "abc"), "Hi, pasted: abc")
        let d = Snippet(name: "Date", text: "{date}")
        XCTAssertFalse(d.expanded().contains("{date}"))
    }
}

final class ClipboardHistoryTests: XCTestCase {
    func entry(_ t: String) -> ClipEntry { ClipEntry(kind: .text, text: t, sourceApp: nil) }

    func testDedupMovesToTop() {
        var h = ClipboardHistory()
        h.add(entry("a")); h.add(entry("b")); h.add(entry("a"))
        XCTAssertEqual(h.entries.map(\.text), ["a", "b"])
    }

    func testIgnoresEmptyAndRepeats() {
        var h = ClipboardHistory()
        XCTAssertFalse(h.add(entry("   \n")))
        XCTAssertTrue(h.add(entry("x")))
        XCTAssertFalse(h.add(entry("x")))
    }

    func testCap() {
        var h = ClipboardHistory(cap: 3)
        for i in 0..<10 { h.add(entry("\(i)")) }
        XCTAssertEqual(h.entries.map(\.text), ["9", "8", "7"])
    }

    func testSearch() {
        var h = ClipboardHistory()
        h.add(entry("Quarterly budget draft")); h.add(entry("lunch order"))
        XCTAssertEqual(h.search("budget QUARTER").map(\.text), ["Quarterly budget draft"])
        XCTAssertEqual(h.search("").count, 2)
    }

    func testClassify() {
        XCTAssertEqual(ClipboardHistory.classify("https://apple.com/mac"), .link)
        XCTAssertEqual(ClipboardHistory.classify("see https://apple.com"), .text)
    }

    func testPreviewCollapsesLines() {
        XCTAssertEqual(entry("one\n\n  two  \nthree").preview, "one ⏎ two ⏎ three")
    }
}
