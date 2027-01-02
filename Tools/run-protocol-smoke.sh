#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
CACHE=${TMPDIR:-/tmp}/muse-gadget-swift-module-cache
BUILD=$(mktemp -d "${TMPDIR:-/tmp}/muse-gadget-protocol-smoke.XXXXXX")
trap 'rm -rf "$BUILD"' EXIT HUP INT TERM
BINARY=$BUILD/protocol-smoke

cd "$ROOT"
swiftc -module-cache-path "$CACHE" \
  App/Sources/Protocol/DeviceIdentity.swift \
  App/Sources/Protocol/MuseExtensionCore.swift \
  App/Sources/Protocol/MuseChatTimeline.swift \
  App/Sources/Protocol/BLEFraming.swift \
  App/Sources/Protocol/PairingCrypto.swift \
  App/Sources/Protocol/NoiseWire.swift \
  App/Sources/Protocol/NoiseXX.swift \
  Tools/ProtocolSmoke/main.swift \
  -o "$BINARY"
"$BINARY"

