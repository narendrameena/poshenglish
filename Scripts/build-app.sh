#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$(cd "$ROOT" && swift build --configuration release --show-bin-path)"
APP="$ROOT/dist/PoshEnglish.app"

cd "$ROOT"
swift build --configuration release --product PoshEnglish

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BUILD_DIR/PoshEnglish" "$APP/Contents/MacOS/PoshEnglish"
cp "$ROOT/Sources/PoshEnglish/AppMetadata/Info.plist" "$APP/Contents/Info.plist"

RESOURCE_BUNDLE="$BUILD_DIR/PoshEnglish_PoshEnglish.bundle"
if [[ -d "$RESOURCE_BUNDLE" ]]; then
    cp -R "$RESOURCE_BUNDLE" "$APP/Contents/Resources/"
fi

ICON_TMP="$(mktemp -d)"
ICONSET="$ICON_TMP/PoshEnglish.iconset"
mkdir -p "$ICONSET"
qlmanage -t -s 1024 -o "$ICON_TMP" "$ROOT/Sources/PoshEnglish/Resources/AppIcon.svg" >/dev/null 2>&1
ICON_PNG="$(find "$ICON_TMP" -maxdepth 1 -name '*.png' -print -quit)"
if [[ -n "$ICON_PNG" ]]; then
    for SIZE in 16 32 128 256 512; do
        sips -z "$SIZE" "$SIZE" "$ICON_PNG" --out "$ICONSET/icon_${SIZE}x${SIZE}.png" >/dev/null
        DOUBLE=$((SIZE * 2))
        sips -z "$DOUBLE" "$DOUBLE" "$ICON_PNG" --out "$ICONSET/icon_${SIZE}x${SIZE}@2x.png" >/dev/null
    done
    iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/PoshEnglish.icns"
fi
rm -rf "$ICON_TMP"

# Siri and Shortcuts only list an app's actions when its bundle carries an
# App Intents index. SwiftPM does not write one, so it is produced here when
# the Xcode tool for it is installed.
CONST_VALUES_DIR="$(find "$ROOT/.build" -type d -path '*Release*' -name 'PoshEnglish-p.build' -print -quit 2>/dev/null || true)"
if [[ -n "$CONST_VALUES_DIR" ]] && command -v python3 >/dev/null 2>&1; then
    python3 "$ROOT/Scripts/write-app-intents-index.py" "$CONST_VALUES_DIR" "$APP/Contents/Resources" \
        || echo "warning: the App Intents index was not written; Siri will not list PoshEnglish"
else
    echo "warning: no compiler metadata found; Siri will not list PoshEnglish"
fi

chmod +x "$APP/Contents/MacOS/PoshEnglish"
# Hardened runtime: blocks code injection into the app, which matters for an
# app that holds Accessibility access.
#
# Signing. With a certificate of your own named "PoshEnglish Local Signing" in
# the keychain, the app keeps its Accessibility permission from one build to
# the next. Without one it is signed ad hoc, and macOS asks again after each
# build. (Keychain Access ▸ Certificate Assistant ▸ Create a Certificate…,
# Identity Type: Self-Signed Root, Certificate Type: Code Signing.)
IDENTITY="PoshEnglish Local Signing"
if security find-identity -p codesigning 2>/dev/null | grep -q "\"$IDENTITY\"" \
   && codesign --force --deep --options runtime --sign "$IDENTITY" "$APP" 2>/dev/null; then
  echo "Signed with $IDENTITY"
else
  codesign --force --deep --options runtime --sign - "$APP"
  echo "Signed ad hoc"
fi
codesign --verify --strict "$APP" && echo "Signature verified (hardened runtime)"

echo "Built $APP"
echo "Built $APP"
