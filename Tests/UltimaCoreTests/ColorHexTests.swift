import XCTest
@testable import UltimaCore

final class ColorHexTests: XCTestCase {
    func testFormats() {
        XCTAssertEqual(ColorHex.string(red: 1, green: 1, blue: 1), "#FFFFFF")
        XCTAssertEqual(ColorHex.string(red: 0, green: 0, blue: 0), "#000000")
        XCTAssertEqual(ColorHex.string(red: 0.5, green: 0.25, blue: 0.75), "#8040BF")
    }
    func testClamps() {
        XCTAssertEqual(ColorHex.string(red: 1.2, green: -0.1, blue: .nan), "#FF0000")
    }
}
