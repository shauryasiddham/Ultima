#!/bin/bash
# Installs (or with --uninstall, removes) Ultima's optional fan helper.
# Run once with sudo. The helper only ever raises fan speed within Apple's own limits, and returns
# the fans to Apple's automatic control whenever Ultima stops or stops checking in.
set -euo pipefail

LABEL="io.github.shauryasiddham.ultima.fanhelper"
DEST="/Library/PrivilegedHelperTools/$LABEL"
PLIST="/Library/LaunchDaemons/$LABEL.plist"
APP="$(cd "$(dirname "$0")/../.." && pwd)"
SRC="$APP/Contents/Helpers/UltimaFanHelper"
# Only accept a helper signed with Ultima's own certificate.
REQUIREMENT='=identifier "io.github.shauryasiddham.ultima.fanhelper" and certificate leaf = H"d1e521f4c4cb13f05c9f9f2b3ee36c5e90cba51e"'

if [ "$(id -u)" != 0 ]; then
  echo "Please run this with sudo (it will ask for your Mac password)."
  exit 1
fi

if [ "${1:-}" = "--uninstall" ]; then
  launchctl bootout system "$PLIST" 2>/dev/null || true   # the helper restores automatic fans as it stops
  rm -f "$PLIST" "$DEST"
  echo "✓ Fan helper removed. Fans are on Apple's automatic control."
  exit 0
fi

codesign --verify --strict -R "$REQUIREMENT" "$SRC" || { echo "✗ The helper's signature doesn't match Ultima's. Not installing."; exit 1; }

launchctl bootout system "$PLIST" 2>/dev/null || true
# Another app (an old fan tool) may have left a single file where the PrivilegedHelperTools folder belongs.
# Keep it (nothing is deleted): turn the spot back into a folder and put that file inside under its own name.
HELPERS=/Library/PrivilegedHelperTools
if [ -e "$HELPERS" ] && [ ! -d "$HELPERS" ]; then
  OTHER="$(codesign -dv "$HELPERS" 2>&1 | sed -n 's/^Identifier=//p')"
  OTHER="${OTHER:-leftover-helper}"
  mv "$HELPERS" "/Library/.ultima-moved-$OTHER"
  mkdir -p "$HELPERS"
  chown root:wheel "$HELPERS"
  chmod 755 "$HELPERS"
  mv "/Library/.ultima-moved-$OTHER" "$HELPERS/$OTHER"
  echo "Moved another app's leftover helper file into $HELPERS/$OTHER"
fi
mkdir -p "$HELPERS"
install -m 755 -o root -g wheel "$SRC" "$DEST"
cat > "$PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array><string>$DEST</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardOutPath</key><string>/var/log/ultima-fans.log</string>
  <key>StandardErrorPath</key><string>/var/log/ultima-fans.log</string>
</dict>
</plist>
PLIST
chown root:wheel "$PLIST"
chmod 644 "$PLIST"
launchctl bootstrap system "$PLIST"
sleep 1
if [ -S /var/run/io.github.shauryasiddham.ultima.fans.sock ]; then
  echo "✓ Fan helper installed and running."
else
  echo "Installed; it may take a moment to start."
fi
