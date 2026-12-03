#!/bin/bash
# Downloads Sparkle's command-line tools (sign_update etc.) for the Sparkle version the app uses,
# caches them in .build/, and prints the folder that contains them.
set -euo pipefail
cd "$(dirname "$0")/.."
[ -f Package.resolved ] || swift package resolve >/dev/null
VERSION="$(python3 -c 'import json; d=json.load(open("Package.resolved")); print([p["state"]["version"] for p in d["pins"] if p["identity"]=="sparkle"][0])')"
DIR=".build/sparkle-tools/$VERSION"
if [ ! -x "$DIR/bin/sign_update" ]; then
  mkdir -p "$DIR"
  curl -fsSL "https://github.com/sparkle-project/Sparkle/releases/download/$VERSION/Sparkle-$VERSION.tar.xz" | tar -xJ -C "$DIR"
fi
echo "$PWD/$DIR/bin"
