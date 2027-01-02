import XCTest
@testable import UltimaCore

final class LinkTests: XCTestCase {
    private func ends() -> (LinkCrypto, LinkCrypto) {
        let key = Data((0..<32).map { UInt8($0) }), a = Data(repeating: 1, count: 16), b = Data(repeating: 2, count: 16)
        return (LinkCrypto(secret: key, phoneNonce: a, macNonce: b, phone: true), LinkCrypto(secret: key, phoneNonce: a, macNonce: b, phone: false))
    }

    /// The number the phone's own test (CoreTest.linkMatchesMac) gives.
    func testMatchesThePhone() throws {
        var (phone, mac) = ends()
        let sealed = try phone.seal(Data("hello".utf8))
        XCTAssertEqual(sealed.map { String(format: "%02x", $0) }.joined(), "3334bd7be48ecf37734d115ea5596c0d9b21ca3ecc")
        XCTAssertEqual(try mac.open(sealed), Data("hello".utf8))
        XCTAssertThrowsError(try mac.open(sealed), "a repeated message is refused")
    }

    func testBothWaysAndTampering() throws {
        var (phone, mac) = ends()
        XCTAssertEqual(try phone.open(mac.seal(Data("hi".utf8))), Data("hi".utf8))
        var bad = try phone.seal(Data("x".utf8))
        bad[0] ^= 1
        XCTAssertThrowsError(try mac.open(bad))
        XCTAssertThrowsError(try mac.open(Data()))
    }
}
