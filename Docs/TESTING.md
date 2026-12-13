# Test Pal Again

Pal Again is [available on the App Store](https://apps.apple.com/us/app/pal-again/id6830354776), and new builds are tested on real older Apple devices before each release. The current confirmed baseline is iPhone 6s on iOS 15.8.8 and iPad (6th generation) on iPadOS 17.7.11. These are the oldest devices we have, not a known limit. The app can be installed on iOS or iPadOS 15 or newer, and a report from any other device, working or not, lets us add it to the description.

## Join the beta

Join through the public [TestFlight link](https://testflight.apple.com/join/jWYJWgHz) to get builds before they reach the App Store. TestFlight itself can no longer be installed on iOS or iPadOS older than 16, unfortunately. If it is already on an iOS 15 device such as the iPhone 6s, it keeps working, so do not delete it. Otherwise use the App Store version there. You can also build the current `main` branch by following [BUILDING.md](BUILDING.md).

**Version 2.0.2** with opt-in testing statistics and the current Muse pairing compatibility fix has its own [TestFlight link](https://testflight.apple.com/join/C3nYXZ7W). A build appears there after Apple's beta review. Installing it replaces the App Store version on that device, and its source is the `feature/2.0-video` branch.

## What to test

- onboarding and permission explanations;
- pairing from Muse Developer Mode;
- reconnecting after relaunch or network changes;
- text, photo and voice chat;
- incoming captions and Muse cards/widgets;
- Light and Dark Mode, Dynamic Type and keyboard behavior;
- camera, location, motion, speech, flashlight, brightness, Shortcuts and approved local-network commands.

In version 2.0, also:

- a live conversation by voice: say your first sentence right away, and note whether Muse hears it;
- a video call: whether Muse's face appears, whether its lips follow its voice, and how the sound is;
- turning the device during a call, muting, **Interrupt** and ending the call;
- **Reset App** in Settings, then setting the gadget up and pairing it again;
- **Back** in the setup guide after **Run Guided Setup Again**.

Report results in [GitHub Issues](https://github.com/exrector/muse-gadget-ios/issues). Include the device model, OS version and exact steps. Never attach an SDK Token, pairing record or private chat content.

For Picture in Picture specifically, first read and extend the Russian physical-device evidence
matrix in [PIP-PHYSICAL-TEST-MATRIX.md](PIP-PHYSICAL-TEST-MATRIX.md). It records the native iOS 15
API boundary, the different observed results on iPhone 6s/iOS 15.8.8 and iPad/iPadOS 17.7.11, and
the mandatory baseline procedure for any new physical iOS or iPadOS version. Do not infer an OS
threshold from a test that also changes the device class.

## Side-by-side device build

The shared `MuseGadgetLegacyDeviceTest` scheme installs `Pal Again Test` as `com.exrector.MuseGadgetLegacy.DeviceTest`, beside the App Store or TestFlight app rather than replacing it. It has its own data container, SDK Token, device identity, pairing and `musegadget-devicetest` Shortcuts callback. Build number 9001 distinguishes it in Device Hub.

The test build has its own HomeKit and Access Wi-Fi Information entitlements, attached only to the separate Device Test App ID. It deliberately has no production App Group, so its widget stays empty and it cannot read production data. Pair `Pal Again Test` as a separate gadget before end-to-end Link and command testing. Never copy the production app's token or pairing files between the two containers.

Before pairing, verify that Settings says **Pairing — Not created**, that Local Network changes to allowed only after a real iOS prompt or a successful re-check, and that the current Wi-Fi name appears after Location is allowed. Apple Home must show its own Connect button and system prompt. Reinstalling the same Device Test build keeps its Keychain, container and iOS privacy decisions; use **Reset App** when a genuinely clean application state is required, and change privacy decisions in iOS Settings.
