import XCTest
@testable import UltimaCore

final class DictationTests: XCTestCase {
    func testPiecesSurviveAPause() {
        var t = DictationText()
        t.add("Turn the", final: false)
        XCTAssertEqual(t.text, "Turn the")
        t.add("Turn the brightness down", final: true)
        t.add("and close", final: false)
        XCTAssertEqual(t.text, "Turn the brightness down and close")
        t.add(" and close Safari", final: true)
        t.add(".", final: true)
        XCTAssertEqual(t.text, "Turn the brightness down and close Safari.")
    }

    func testVocabulary() {
        XCTAssertEqual(DictationText.vocabulary([["Ghostty", "X", "123"], ["ghostty", "Aarav "]]), ["Ghostty", "Aarav"])
        XCTAssertEqual(DictationText.vocabulary([["One", "Two", "Three"]], limit: 2), ["One", "Two"])
    }
}
