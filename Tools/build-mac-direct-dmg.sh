#!/bin/bash
set -euo pipefail

# Build Universal (arm64 + x86_64) Direct / Power Edition of Pal Again for macOS
# (App Sandbox = false: enables system.run, shortcuts.list/run CLI, audio.volume, media.control)

ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
OUT_DIR="${1:-/tmp/pal-mac-direct-release}"
DERIVED="$OUT_DIR/derived"
DMG_NAME="Pal-Again-macOS-Direct.dmg"
DMG_PATH="$OUT_DIR/$DMG_NAME"

mkdir -p "$OUT_DIR"
STAGING="$(mktemp -d "$OUT_DIR/stage.XXXXXX")"
"$ROOT/Tools/build-mac-direct-app.sh" "$DERIVED"
APP_PATH="$DERIVED/Build/Products/Release/Pal Again.app"
SIGN_ID="$(codesign -dvv "$APP_PATH" 2>&1 | sed -n 's/^Authority=\(Developer ID Application: .*\)/\1/p')"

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

(cd "$OUT_DIR" && shasum -a 256 "$DMG_NAME" > "$DMG_NAME.sha256")
echo "==> Done:"
ls -lh "$DMG_PATH"
cat "$DMG_PATH.sha256"
