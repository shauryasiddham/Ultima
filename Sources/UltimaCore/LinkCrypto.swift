import CryptoKit
import Foundation

/// One phone connection's encryption. Fresh keys from the shared secret and both sides' random numbers, and counted messages,
/// so nothing can be read, changed or replayed. The phone's half is android/…/MacLink.kt; LinkTests holds both to the same numbers.
public struct LinkCrypto {
    private let mine: SymmetricKey, theirs: SymmetricKey
    private var sent: UInt64 = 0, got: UInt64 = 0

    public init(secret: Data, phoneNonce: Data, macNonce: Data, phone: Bool) {
        func derive(_ way: String) -> SymmetricKey {
            SymmetricKey(data: Data(HMAC<SHA256>.authenticationCode(for: Data(way.utf8) + phoneNonce + macNonce, using: SymmetricKey(data: secret))))
        }
        let up = derive("c2s"), down = derive("s2c")
        mine = phone ? up : down
        theirs = phone ? down : up
    }

    private func nonce(_ n: UInt64) throws -> AES.GCM.Nonce {
        try AES.GCM.Nonce(data: Data(count: 4) + withUnsafeBytes(of: n.bigEndian) { Data($0) })
    }

    public mutating func seal(_ d: Data) throws -> Data {
        let box = try AES.GCM.seal(d, using: mine, nonce: nonce(sent))
        sent += 1
        return Data(box.ciphertext) + Data(box.tag)   // plain copies, so counting starts at 0
    }

    public mutating func open(_ d: Data) throws -> Data {
        guard d.count >= 16 else { throw CocoaError(.coderInvalidValue) }
        let out = try AES.GCM.open(.init(nonce: nonce(got), ciphertext: Data(d.dropLast(16)), tag: Data(d.suffix(16))), using: theirs)
        got += 1
        return out
    }
}
