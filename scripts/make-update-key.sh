#!/bin/bash
# One-time: creates the private key that signs Ultima updates (EdDSA / Ed25519, Sparkle's format).
# Ultima only installs an update if it was signed with this key, so keep it safe and never commit it.
# Prints the matching public key, which goes in Support/Info.plist (SUPublicEDKey).
#
#   scripts/make-update-key.sh           create the key (no-op if it exists), print the public key
set -euo pipefail
KEY_DIR="${ULTIMA_SIGNING_DIR:-$HOME/Developer/Ultima-signing}"
KEY="$KEY_DIR/sparkle_private_key"
SWIFT="$(mktemp -d)/key.swift"

cat > "$SWIFT" <<'SW'
import CryptoKit
import Foundation
let path = CommandLine.arguments[1]
let key: Curve25519.Signing.PrivateKey
if let existing = try? String(contentsOfFile: path, encoding: .utf8),
   let raw = Data(base64Encoded: existing.trimmingCharacters(in: .whitespacesAndNewlines)) {
    key = try Curve25519.Signing.PrivateKey(rawRepresentation: raw.prefix(32))
} else {
    key = Curve25519.Signing.PrivateKey()
    let old = umask(0o077)
    try key.rawRepresentation.base64EncodedString().write(toFile: path, atomically: true, encoding: .utf8)
    umask(old)
    FileHandle.standardError.write("Created \(path)\n".data(using: .utf8)!)
}
print(key.publicKey.rawRepresentation.base64EncodedString())
SW

mkdir -p "$KEY_DIR"
chmod 700 "$KEY_DIR"
swift "$SWIFT" "$KEY"
