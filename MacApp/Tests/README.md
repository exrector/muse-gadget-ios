# Desktop geometry and renderer regression checks

These standalone tests exercise the production geometry and render-selection epoch
without launching Pal Again or requiring a paired Muse device.

```sh
swiftc -target arm64-apple-macos12.0 MacApp/Sources/MacWindowGeometry.swift MacApp/Tests/MacWindowGeometryTests.swift -o /tmp/pal-mac-geometry-arm64
/tmp/pal-mac-geometry-arm64
swiftc -target x86_64-apple-macos12.0 MacApp/Sources/MacWindowGeometry.swift MacApp/Tests/MacWindowGeometryTests.swift -o /tmp/pal-mac-geometry-x86_64
/tmp/pal-mac-geometry-x86_64
```

On Apple Silicon the latter requires Rosetta; it does not certify an actual
Monterey installation. Physical Mac checks: restore chat on a small screen after
saving a tall frame on an external monitor; resize chat and move pointer into its
text area; restore the orb after removing an external display; enable live avatar
cutout where supported, then quickly change states and replace the active clip.
On Monterey verify ordinary avatar playback, drag/resize, pairing, microphone/
camera permissions, call audio/video and attachment playback without newer OS
effects. Live cutout is limited to supported Apple Silicon/macOS 14+.


## Nonblocking Keychain startup

No real Keychain access is needed to run the standalone failure-injection tests.

```sh
swiftc -target arm64-apple-macos12.0 App/Sources/Protocol/DeviceIdentity.swift App/Sources/Services/CredentialStore.swift MacApp/Tests/MacStartupCredentialTests.swift -o /tmp/pal-mac-keychain-arm64
/tmp/pal-mac-keychain-arm64
swiftc -target x86_64-apple-macos12.0 App/Sources/Protocol/DeviceIdentity.swift App/Sources/Services/CredentialStore.swift MacApp/Tests/MacStartupCredentialTests.swift -o /tmp/pal-mac-keychain-x86_64
/tmp/pal-mac-keychain-x86_64
```

These verify the bootstrap policy, not the physical Security framework prompt.
For a migrated signed build, test the waiting panel while macOS requests permission,
denial and Retry, then approval and the original pairing/identity. No reset or
Bluetooth re-pairing is required merely because access to an item was denied.
