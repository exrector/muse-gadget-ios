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

# Auto-detect Developer ID Application certificate (fallback to ad-hoc "-" if not installed yet)
DEV_ID="${CODE_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk -F'"' '/Developer ID Application:/ {print $2; exit}')}"
SIGN_ID="${DEV_ID:-"-"}"
echo "==> Signing identity: $SIGN_ID"

SIGN_FLAGS="--options=runtime"
if [[ "$SIGN_ID" != "-" ]]; then
  SIGN_FLAGS="--timestamp --options=runtime"
fi

echo "==> Building Universal Release (arm64 + x86_64) without App Sandbox..."
xcodebuild \
  -project "$ROOT/MuseGadgetLegacy.xcodeproj" \
  -scheme PalMacAgain \
  -configuration Release \
  -destination 'generic/platform=macOS' \
  -derivedDataPath "$DERIVED" \
  CODE_SIGN_ENTITLEMENTS="$ROOT/MacApp/PalMacAgain.Direct.entitlements" \
  CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO \
  CODE_SIGN_STYLE=Manual \
  CODE_SIGN_IDENTITY="$SIGN_ID" \
  CODE_SIGNING_REQUIRED=YES \
  CODE_SIGNING_ALLOWED=YES \
  OTHER_CODE_SIGN_FLAGS="$SIGN_FLAGS" \
  build

APP_PATH="$DERIVED/Build/Products/Release/Pal Again.app"
if [[ ! -d "$APP_PATH" ]]; then
  echo "ERROR: Built app not found at $APP_PATH" >&2
  exit 1
fi

echo "==> Verifying architecture & entitlements..."
file "$APP_PATH/Contents/MacOS/Pal Again"
codesign -d --entitlements - "$APP_PATH" 2>&1 | grep -A 2 -E "app-sandbox|apple-events" || true

echo "==> Creating DMG at $DMG_PATH..."
cp -R "$APP_PATH" "$STAGING/"
ln -s /Applications "$STAGING/Applications"

hdiutil create \
  -volname "Pal Again (macOS Direct)" \
  -srcfolder "$STAGING" \
  -ov \
  -format UDZO \
  "$DMG_PATH"

if [[ "$SIGN_ID" != "-" ]]; then
  echo "==> Signing DMG with $SIGN_ID..."
  codesign --force --sign "$SIGN_ID" --timestamp "$DMG_PATH"
  RESOLVED_NOTARY_PROFILE="${NOTARY_PROFILE:-pal-notary}"
  if [[ -n "$RESOLVED_NOTARY_PROFILE" && "${SKIP_NOTARIZATION:-0}" != "1" ]]; then
    echo "==> Notarizing DMG using profile $RESOLVED_NOTARY_PROFILE..."
    xcrun notarytool submit "$DMG_PATH" --keychain-profile "$RESOLVED_NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG_PATH"
    xcrun stapler validate "$DMG_PATH"
  fi
fi

shasum -a 256 "$DMG_PATH" > "$DMG_PATH.sha256"
echo "==> Done:"
ls -lh "$DMG_PATH"
cat "$DMG_PATH.sha256"
