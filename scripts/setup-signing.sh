#!/bin/bash
# One-time: creates a private, self-signed code-signing certificate named "Ultima Local Signing"
# in your login keychain. Signing every build with the same certificate means macOS remembers
# the permissions you grant Ultima (Accessibility, Screen Recording...) across updates.
# It is not an Apple Developer ID; it never leaves this Mac.
set -euo pipefail
NAME="Ultima Local Signing"
if security find-identity -p codesigning | grep -q "$NAME"; then
  echo "✓ '$NAME' already exists."; exit 0
fi
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cat > "$TMP/cert.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
CNF
openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$TMP/cert.cnf" \
  -keyout "$TMP/key.pem" -out "$TMP/cert.pem" 2>/dev/null
PASS="ultima-$RANDOM"
openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -out "$TMP/id.p12" -passout "pass:$PASS" -name "$NAME" 2>/dev/null
security import "$TMP/id.p12" -k "$HOME/Library/Keychains/login.keychain-db" -P "$PASS" -T /usr/bin/codesign >/dev/null
# Trust it for code signing only (macOS may ask for your password once).
security add-trusted-cert -r trustRoot -p codeSign -k "$HOME/Library/Keychains/login.keychain-db" "$TMP/cert.pem"
echo "✓ Created '$NAME'."
