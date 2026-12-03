#!/bin/bash
# Builds, installs to /Applications, and (re)launches Ultima. Extra args are passed to the app.
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/build.sh "${CONFIG:-release}"
pkill -x Ultima 2>/dev/null || true
sleep 0.3
rm -rf /Applications/Ultima.app
cp -R build/Ultima.app /Applications/Ultima.app
open /Applications/Ultima.app --args "$@"
echo "✓ Ultima is running"
