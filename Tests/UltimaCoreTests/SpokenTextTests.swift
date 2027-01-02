import XCTest
@testable import UltimaCore

final class SpokenTextTests: XCTestCase {
    func testSymbolsBecomeWords() {
        for (written, said) in [
            ("That costs $12.50.", "That costs 12.50 dollars."),
            ("It's $1 each, S$3,200 in all.", "It's 1 dollar each, 3,200 Singapore dollars in all."),
            ("Apple made $94 billion.", "Apple made 94 billion dollars."),
            ("$1 million or $1.50", "1 million dollars or 1.50 dollars"),
            ("31°C, feels like 35°", "31 degrees, feels like 35 degrees"),
            ("**Done.**\nSalt & pepper", "Done. Salt and pepper"),
            ("The volume is at 40%.", "The volume is at 40%."),
        ] { XCTAssertEqual(SpokenText.plain(written), said) }
    }
}
