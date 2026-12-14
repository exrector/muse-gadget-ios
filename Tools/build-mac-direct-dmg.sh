#!/bin/bash
set -euo pipefail

# Build Universal (arm64 + x86_64) Direct / Power Edition of Pal Again for macOS
# (App Sandbox = false: enables system.run, shortcuts.list/run CLI, audio.volume, media.control)

ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
OUT_DIR="${1:-/tmp/pal-mac-direct-release}"
DERIVED="$OUT_DIR/derived"
STAGING="$OUT_DIR/dmg-staging"
DMG_NAME="Pal-Again-macOS-Direct-PreAlpha.dmg"
DMG_PATH="$OUT_DIR/$DMG_NAME"

rm -rf "$OUT_DIR"
mkdir -p "$STAGING"

echo "==> Building Universal Release (arm64 + x86_64) without App Sandbox..."
xcodebuild \
  -project "$ROOT/MuseGadgetLegacy.xcodeproj" \
  -scheme PalMacAgain \
  -configuration Release \
  -destination 'generic/platform=macOS' \
  -derivedDataPath "$DERIVED" \
  CODE_SIGN_ENTITLEMENTS="$ROOT/MacApp/PalMacAgain.Direct.entitlements" \
  CODE_SIGN_IDENTITY="-" \
  CODE_SIGNING_REQUIRED=YES \
  CODE_SIGNING_ALLOWED=YES \
  build

APP_PATH="$DERIVED/Build/Products/Release/Pal Again.app"
if [[ ! -d "$APP_PATH" ]]; then
  echo "ERROR: Built app not found at $APP_PATH" >&2
  exit 1
fi

echo "==> Verifying architecture & entitlements..."
file "$APP_PATH/Contents/MacOS/Pal Again"
codesign -d --entitlements - "$APP_PATH" 2>&1 | grep -A 2 "app-sandbox" || true

echo "==> Creating DMG at $DMG_PATH..."
cp -R "$APP_PATH" "$STAGING/"
ln -s /Applications "$STAGING/Applications"

hdiutil create \
  -volname "Pal Again (macOS Direct Pre-Alpha)" \
  -srcfolder "$STAGING" \
  -ov \
  -format UDZO \
  "$DMG_PATH"

shasum -a 256 "$DMG_PATH" > "$DMG_PATH.sha256"
echo "==> Done:"
ls -lh "$DMG_PATH"
cat "$DMG_PATH.sha256"
