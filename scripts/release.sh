#!/bin/bash
# Publishes a new version of Ultima. Every installed copy picks it up automatically.
#
#   scripts/release.sh                      next patch version (0.1.0 → 0.1.1)
#   scripts/release.sh minor "What's new"   next minor version, with release notes
#   scripts/release.sh 1.0.0 "Notes"        an exact version
#
# Steps: bump version → build → sign app → zip → EdDSA-sign zip → write appcast → GitHub release.
# Needs: Xcode, `gh` signed in, and the update key from scripts/make-update-key.sh.
set -euo pipefail
cd "$(dirname "$0")/.."

REPO="shauryasiddham/Ultima"
BRANCH="${ULTIMA_RELEASE_BRANCH:-claude/dazzling-cray-volj19}"
KEY_FILE="${ULTIMA_SPARKLE_KEY:-$HOME/Developer/Ultima-signing/sparkle_private_key}"
BUMP="${1:-patch}"
NOTES="${2:-Improvements and fixes.}"

[ -f "$KEY_FILE" ] || { echo "✗ No update-signing key at $KEY_FILE. Run scripts/make-update-key.sh first."; exit 1; }
command -v gh >/dev/null || { echo "✗ GitHub CLI (gh) not found."; exit 1; }

# 1. Version: the next one after the newest published release (or VERSION if none yet).
LATEST="$(gh release list --repo "$REPO" --limit 1 --exclude-drafts --exclude-pre-releases --json tagName --jq '.[0].tagName // ""' | sed 's/^v//')"
BASE="${LATEST:-$(cat VERSION)}"
IFS=. read -r MA MI PA <<< "$BASE"
case "$BUMP" in
  major) NEW="$((MA + 1)).0.0" ;;
  minor) NEW="$MA.$((MI + 1)).0" ;;
  patch) NEW="$MA.$MI.$((PA + 1))" ;;
  *)     NEW="$BUMP" ;;
esac
echo "$NEW" > VERSION
echo "▸ Releasing Ultima $NEW (previous: ${LATEST:-none})"

# 2. Build and sign the app.
scripts/build.sh release
APP="build/Ultima.app"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$APP/Contents/Info.plist")"

# 3. Package.
mkdir -p dist
ZIP="dist/Ultima-$NEW.zip"
rm -f "$ZIP"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"

# 4. Sign the zip with the update key (Sparkle's sign_update, matching the bundled Sparkle version).
TOOLS="$(scripts/sparkle-tools.sh)"
SIGNATURE="$("$TOOLS/sign_update" --ed-key-file "$KEY_FILE" "$ZIP")"   # sparkle:edSignature="…" length="…"

# 5. Appcast: the small feed every installed Ultima reads to learn about this version.
URL="https://github.com/$REPO/releases/download/v$NEW/Ultima-$NEW.zip"
NOTES_HTML="$(printf '%s\n' "$NOTES" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' -e 's#^[-•] *\(.*\)#<li>\1</li>#')"
case "$NOTES_HTML" in *"<li>"*) NOTES_HTML="<ul>$NOTES_HTML</ul>" ;; *) NOTES_HTML="<p>$NOTES_HTML</p>" ;; esac
cat > dist/appcast.xml <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Ultima</title>
    <item>
      <title>Ultima $NEW</title>
      <pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')</pubDate>
      <sparkle:version>$BUILD</sparkle:version>
      <sparkle:shortVersionString>$NEW</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <description><![CDATA[$NOTES_HTML]]></description>
      <enclosure url="$URL" type="application/octet-stream" $SIGNATURE />
    </item>
  </channel>
</rss>
XML

# 6. Publish. The release becomes "latest", so the feed URL in Info.plist now points at it.
gh release create "v$NEW" "$ZIP" dist/appcast.xml \
  --repo "$REPO" --target "$BRANCH" --title "Ultima $NEW" --notes "$NOTES"
echo "✓ Published Ultima $NEW (build $BUILD): https://github.com/$REPO/releases/tag/v$NEW"
