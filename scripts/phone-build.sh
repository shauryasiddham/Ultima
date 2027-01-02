#!/bin/zsh
# Builds and signs the Ultron phone app. With --install, also puts it on the phone connected by USB.
# Tools live in ~/Developer/android-tools (jdk, sdk); the signing key in ~/Developer/Ultima-signing (never in git).
set -euo pipefail
cd "${0:A:h}/../android"
TOOLS="$HOME/Developer/android-tools" KEYS="$HOME/Developer/Ultima-signing"
export JAVA_HOME="$TOOLS/jdk/Contents/Home" ANDROID_HOME="$TOOLS/sdk"
KEY="$KEYS/ultron-android.p12" PASS="$KEYS/ultron-android.password"
if [[ ! -f "$KEY" ]]; then
  # Losing this key means the app must be removed from the phone before a new version installs.
  umask 077
  openssl rand -hex 24 > "$PASS"
  "$JAVA_HOME/bin/keytool" -genkeypair -keystore "$KEY" -storetype PKCS12 -storepass:file "$PASS" -keypass:file "$PASS" -alias ultron \
    -keyalg EC -groupname secp256r1 -validity 20000 -dname "CN=Ultron" >/dev/null 2>&1
fi
export ULTRON_KEYSTORE="$KEY" ULTRON_KEYSTORE_PASSWORD="$(cat "$PASS")" ULTRON_BUILD="$(( $(date +%s) / 60 ))"
echo "sdk.dir=$ANDROID_HOME" > local.properties
./gradlew --console=plain -q assembleRelease
mkdir -p ../dist && cp app/build/outputs/apk/release/app-release.apk ../dist/Ultron.apk
echo "✓ Built dist/Ultron.apk"
if [[ "${1:-}" == "--install" ]]; then adb ${2:+-s "$2"} install -r ../dist/Ultron.apk; fi
