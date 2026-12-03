#!/bin/bash
# Builds Ultima.app into ./build. Usage: scripts/build.sh [debug|release]
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${1:-release}"
VERSION="$(cat VERSION)"
BUILD_NUMBER="${ULTIMA_BUILD_NUMBER:-$(date -u +%Y%m%d%H%M)}"  # always increases, which Sparkle needs
APP="build/Ultima.app"
IDENTITY="${ULTIMA_SIGN_IDENTITY:-Ultima Local Signing}"

echo "▸ Compiling ($CONFIG)…"
swift build -c "$CONFIG" --arch arm64
BIN_DIR="$(swift build -c "$CONFIG" --arch arm64 --show-bin-path)"

echo "▸ Assembling $APP…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BIN_DIR/Ultima" "$APP/Contents/MacOS/Ultima"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD_NUMBER/" Support/Info.plist > "$APP/Contents/Info.plist"
[ -f Support/AppIcon.icns ] && cp Support/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# Embed any frameworks SwiftPM produced (Sparkle, later).
for fw in "$BIN_DIR"/*.framework; do
  [ -e "$fw" ] && cp -R "$fw" "$APP/Contents/Frameworks/"
done
install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/Ultima" 2>/dev/null || true

# A stable signing identity keeps macOS permissions (Accessibility etc.) across updates.
# Created once by scripts/setup-signing.sh; falls back to ad-hoc if it's missing.
sign() {
  codesign --force --sign "$IDENTITY" "$@" 2>/dev/null || {
    echo "  (signing ad-hoc: run scripts/setup-signing.sh once for a stable identity)"
    codesign --force --sign - "$@"
  }
}
echo "▸ Signing…"
for fw in "$APP"/Contents/Frameworks/*.framework; do
  [ -e "$fw" ] && sign "$fw"
done
sign --identifier io.github.shauryasiddham.ultima "$APP"
codesign -dvv "$APP" 2>&1 | grep -E "Authority|Signature=" || true
echo "✓ Built $APP (v$VERSION, build $BUILD_NUMBER)"
