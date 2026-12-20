#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
dir=Tools/PhonePair
out="$dir/build"
mkdir -p "$out"
xcrun swiftc -swift-version 5 -O -D PAL_PAIR_HELPER -module-cache-path "$out/Modules" \
  App/Sources/Protocol/{DeviceIdentity,BLEFraming,PairingCrypto,PhonePair}.swift \
  App/Sources/Services/CredentialStore.swift App/Sources/Bluetooth/{PairingCoordinator,MusePeripheral}.swift \
  "$dir/main.swift" -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker "$dir/Info.plist" \
  -o "$out/PalPhonePair"
codesign --force --sign - --identifier com.exrector.PalPhonePair "$out/PalPhonePair"
