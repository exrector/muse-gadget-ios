#!/bin/bash
# Local installs and DMGs must use the same Developer ID requirement.
set -euo pipefail
ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
DERIVED="${1:-/tmp/pal-mac-direct-release/derived}"
IDENTITIES="$(security find-identity -v -p codesigning | awk -F'"' '/"Developer ID Application:/ {print $2}')"
SIGN_ID="${CODE_SIGN_IDENTITY:-$IDENTITIES}"
if [[ "$SIGN_ID" != "Developer ID Application: "* || "$SIGN_ID" == *$'\n'* ]] ||
   ! grep -Fxq "$SIGN_ID" <<< "$IDENTITIES"; then
  echo 'Select one installed Developer ID Application certificate with CODE_SIGN_IDENTITY.' >&2
  exit 1
fi
args=(ONLY_ACTIVE_ARCH=NO)
if [[ -n "${PAL_BUILD_NUMBER:-}" ]]; then args+=("CURRENT_PROJECT_VERSION=$PAL_BUILD_NUMBER"); fi
xcodebuild -project "$ROOT/MuseGadgetLegacy.xcodeproj" -scheme PalMacAgain \
  -configuration Release -destination 'generic/platform=macOS' -derivedDataPath "$DERIVED" \
  CODE_SIGN_ENTITLEMENTS="$ROOT/MacApp/PalMacAgain.Direct.entitlements" \
  CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO CODE_SIGN_STYLE=Manual \
  CODE_SIGN_IDENTITY="$SIGN_ID" CODE_SIGNING_REQUIRED=YES CODE_SIGNING_ALLOWED=YES \
  OTHER_CODE_SIGN_FLAGS="--timestamp --options=runtime" \
  "${args[@]}" build
APP="$DERIVED/Build/Products/Release/Pal Again.app"
codesign --verify --deep --strict "$APP"
codesign -dvv "$APP" 2>&1 | grep -Fx "Authority=$SIGN_ID" >/dev/null
archs="$(lipo -archs "$APP/Contents/MacOS/Pal Again")"
[[ " $archs " == *" arm64 "* && " $archs " == *" x86_64 "* ]]
