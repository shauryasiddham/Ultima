import XCTest
@testable import UltimaCore

final class SpokenPartTests: XCTestCase {
    func testFirstSentence() {
        for (text, said) in [
            ("It will rain at 4.30 p.m. today. Take an umbrella.", "It will rain at 4.30 p.m. today."),
            ("Yes. Dr. Tan is free at three. Shall I book it?", "Yes. Dr. Tan is free at three."),
            ("No full stop here", "No full stop here"),
            ("It costs $3.50! Cheap.", "It costs $3.50!"),
        ] { XCTAssertEqual(SpokenPart.firstSentence(text), said) }
    }

    func testJustAWord() {
        let long = "Safari is on the left and the volume is down."
        func say(_ m: SpokenPart.Moment, _ t: String? = nil, _ p: Persona = .ultron) -> String? { SpokenPart.word.say(t ?? long, m, as: p) }
        XCTAssertEqual(say(.start), "Very well.")
        XCTAssertEqual(say(.done), "Done.")
        XCTAssertEqual(say(.answer), "It's on your screen.")
        XCTAssertEqual(say(.failed), "That didn't work.")
        XCTAssertEqual(say(.question), "Shall I proceed?")
        XCTAssertEqual(say(.answer, "Good evening."), "Good evening.")
        XCTAssertNil(say(.step))
        XCTAssertNil(say(.done, ""))
        XCTAssertEqual(SpokenPart.whole.say(long, .done, as: .jarvis), long)
    }
}
