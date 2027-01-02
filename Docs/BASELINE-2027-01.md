# January 2027 development baseline

This checkpoint consolidates the public product and its tested reliability improvements without incorporating private research, hardware lab material, or personal test data.

## Scope

- Pairing and connection health: bounded local diagnostics, pairing-scoped startup, and malformed pairing/Noise input rejection.
- BLE fragmentation boundaries; chat replay coalescing with session isolation.
- Authenticated RTP padding/empty-audio handling, preserving media order; separate empty, silence and dropped-audio counters.
- Classic compact-screen connection header, explicit attachment preview close, desktop chat scroll restoration.
- macOS avatar render ownership, window geometry, and nonblocking Keychain authorization.
- Simulator-only offline UI fixtures and opt-in physical navigation smoke tests.
- Compatibility with older Xcode SDKs and explicit third-party licensing metadata.

Existing call, chat, media, wake phrase, and optional DockKit functionality remains in the product. Experimental work is not a claim of complete hardware or service support. The optional DockKit alpha remains separately gated, and motor research is not included in the new reliability changes.

## Verification

Run the protocol and license checks:
```sh
./Tools/run-protocol-smoke.sh
python3 Tools/check-license-metadata.py
```

Use the `MuseGadgetLegacy` scheme for unit tests and iOS Debug/Release builds, and the `PalMacAgain` scheme for macOS builds. See [desktop regression checks](../MacApp/Tests/README.md). Use `PalUISmoke` on an iPhone and iPad simulator; fixtures are compiled only into Debug simulator apps and do not use a live account. `PalPhysicalUISmoke` is opt-in and acts on an already installed, paired, idle physical device: it checks idle controls, settings, both interface modes, and opens/closes the Modern chat overlay, restoring the starting mode. It does not initiate calls or send messages, interact with media, or control motors. Use a compatible signed development runner on iOS 17+; current XCTest runners cannot execute on an iOS 15 phone. That is a test-tool limitation, not a change to the app's minimum iOS version.

The smoke suite is not a substitute for end-to-end tests of voice, video, permissions, old hardware, and live services. Do not claim results for a device or an OS that was not tested. Full-duplex service interruption decisions and context-aware real-time voice routing remain subject to Muse server behavior. Long-window pre-call context delivery, further avatar assets and hardware experiments are not certified here.

The baseline tag identifies a source checkpoint, not a new App Store submission. The historical App Store 2.3 build 34 is identified separately.
