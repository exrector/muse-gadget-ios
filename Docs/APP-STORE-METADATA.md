# Pal Again — App Store metadata

Release-ready drafts for the iOS/iPadOS 2.2 build with 11 interface languages. Use the localized cards alongside this English card; do not publish copy claiming 11 languages until the submitted build includes them.

## Release preflight

- The current public App Store version may have fewer languages; verify the selected build and its supported locales before submitting the localized descriptions and release notes.
- Check the current App Store Connect drafts first; preserve existing approved names, URLs and copyright ownership. Confirm the required copyright year and owner rather than replacing the existing entity automatically.
- Apple limits promotional text to 170 characters, keywords to 100 UTF-8 bytes, and descriptions/release notes to 4,000 characters. Avoid other app/company names in keywords. See https://developer.apple.com/help/app-store-connect/reference/app-information/platform-version-information/.
- Check the locale-specific name/subtitle, screenshots, description, keywords and release notes in App Store Connect.

## App Store Connect fields

| Field | Value |
|---|---|
| Name | Pal Again |
| Subtitle | SDK client Muse AI |
| Category | Utilities, then Productivity |
| Copyright | Cognitive Labs |
| Support URL | https://exrector.com/apps/support#palagain |
| Marketing URL | https://exrector.com/apps/ |
| Privacy policy URL | https://exrector.com/apps/palagain/privacy |
| Support email | support@exrector.com |

## Promotional text

Give your old iPhone, iPad, or iPod touch a new job as a Muse gadget. Live calls, Hey Muse, chat, and smart home controls. No ads or subscription.

## Keywords

`gadget,assistant,companion,old,device,reuse,voice,chat,avatar,widget,smarthome,legacy`

## Description

Pal Again gives an older iPhone, iPad, or iPod touch a new job: a gadget for your Muse, with a screen, microphone, speaker, camera and sensors.

WHAT THIS APP IS

The open-source Muse Gadget SDK defines the protocol used by ESP32 and Linux gadgets. Pal Again independently implements it for iOS and iPadOS, using the same pairing, connection and command protocol. No soldering or terminal required.

Pal Again is a client. Your assistant, your account and your conversations live with Muse. The app gives your assistant a place on your device to see, hear and speak.

WHAT IT DOES

• An avatar with your assistant's own face and name, moving as it listens, thinks and speaks
• Live voice and video calls with Muse (beta), with full-duplex conversation and call transcripts in chat
• On-device "Hey Muse" wake word on the main screen
• Text chat, photos, PDFs and voice notes
• Apple Health (read and write), Apple Home (iOS/iPadOS 16.2+), Calendar, Reminders and smart timers
• Speech through the device's speaker
• Cards and captions on screen, and widgets in every size your device offers
• Commands Muse can use: camera, location, motion sensors, vibration, flashlight, screen brightness and device status
• Apple Shortcuts and local-network devices, each allowed by a tap on the device
• On supported iPhones, optional DockKit stand control and local tracking. On supported iPhones, Muse can measure the distance to a surface directly ahead through the front TrueDepth camera when a compatible stand is connected.
• An explicit list of commands. iOS has no shell, so Muse cannot run arbitrary code or read arbitrary files

Voice/video calls require a Muse account with calls enabled. If your Muse app has no call button, calls will not work here either. Other features remain available.

WHAT YOU NEED

• A different phone with the Muse app and Developer Mode. A phone running Muse cannot be its own gadget
• Your own SDK Token from gadgets.muse.ai. Pal Again does not include one
• Keep the app visible for ordinary gadget features. iOS can suspend the connection in the background; it reconnects when reopened. A stand and charger are ideal.

Confirmed on iPhone 6s with iOS 15.8.8 and iPad (6th generation) with iPadOS 17.7.11, the oldest devices we have to test on. It can be installed on iPhone, iPad, and iPod touch running iOS or iPadOS 15 or later, so other devices may work as well. We would love to hear how yours does. Available in 11 interface languages.

YOUR DATA

No sign-up, advertising SDK or cross-app tracking. Pal Again communicates directly with Muse and transfers feature data only when you or Muse use that feature. iOS requests permissions; features stay off until enabled. Your SDK Token stays in the iOS Keychain.

After pairing, the app asks once whether to send anonymous testing statistics: app-flow steps, features used, results and errors, device and app versions, and Apple MetricKit crash and hang reports. They never include chat text or call transcripts, tokens, names, files, photos or audio, and can be turned off in Settings.

WHY IT COSTS SOMETHING

This is a one-time purchase, with no subscription, advertising or in-app purchases. The source is publicly available under the licensing terms in the repository (original Pal Again material: Pal Again Noncommercial and No AI License 1.0; upstream and third-party material retains its own terms). You can build and sign it yourself subject to those terms. The price is for the ready-to-install version. It covers the Apple Developer membership, signed builds and App Store delivery, testing on older hardware, and continued work on fixes and new features.

SOURCE CODE AND SUPPORT

Pal Again: github.com/exrector/muse-gadget-ios
Muse Gadget SDK: github.com/facebookincubator/muse-gadget-sdk

Found a bug? Use Send a Report in Settings, or write to support@exrector.com.

Pal Again is an independent community project. Muse and related marks belong to their respective owners.

## What's New (2.2 / App Store)

• Six new interface languages: Traditional Chinese, Korean, German, French, Brazilian Portuguese and Italian. Pal Again now supports 11 languages.
• Improved call interface and status captions during conversations.
• Classic and Modern layouts, with optional server-provided call captions in the full-screen view.

## Archived version 2.0 additions

Historical 2.0 wording, retained for reference only. The current description above includes the call availability warning.

```
LIVE VOICE AND VIDEO CALLS WITH MUSE (BETA)

• Talk with Muse hands-free, by voice or as a video call with Muse's own talking avatar
• In a voice call your words and Muse's appear in the chat as you talk; in a video call the chat fills in after you hang up

IMPORTANT: CALLS DEPEND ON YOUR MUSE ACCOUNT
Meta turns voice and video calls on or off for each Muse account. If the Muse app on your phone has no call button, calls will not work in Pal Again either. Chat, photos, voice notes and commands work regardless.
```

The 2.0 "What's New" text starts with the same warning: "Calls depend on your Muse account: if the Muse app has no call button, calls will not work here either."

## App Review notes

Pal Again is an iOS and iPadOS implementation of the open-source Muse Gadget SDK:
https://github.com/facebookincubator/muse-gadget-sdk

The SDK includes clients for ESP32 and Linux. This app is the same kind of client, written natively for iOS, and its source is public:
https://github.com/exrector/muse-gadget-ios

WHY THERE IS NO DEMO ACCOUNT
Pairing needs a Muse Gadget SDK Token. It is personal to one Muse account, and its terms do not allow sharing it (https://gadgets.muse.ai/sdk-terms), so we cannot provide one. Anyone with Muse can create their own at gadgets.muse.ai. Pairing also needs a second phone with the Muse app and Developer Mode. Without pairing, you can review the guided setup and its explanations of each permission.

PERMISSIONS
Each one is asked for when it is first needed, and the app keeps working if it is denied.
- Bluetooth: Muse pairing and local control of a compatible motorized stand when the optional stand feature is enabled.
- Local network: finding devices and sending requests the person allows.
- Camera and microphone: photos and voice notes the person sends, commands from Muse while the app is open, and optional DockKit tracking and TrueDepth distance measurement.

TRUEDEPTH / DOCKKIT TEST
On a supported iPhone with iOS 18 or later and a paired compatible DockKit stand, enable DockKit in Settings and allow camera access. Ask the paired Muse assistant: “Measure the distance straight ahead.” This invokes the front TrueDepth depth reader. Samples are processed locally; only a numerical measurement and related measurement metadata are returned, not a depth map or facial identity data. Optional Local perception in Hold uses synchronized RGB and depth on supported devices; numeric observations require telemetry permission. This is not Face ID or authentication.
- Location: identifying the Wi-Fi network during pairing, and commands from Muse while the app is open.
- Motion: a short sensor reading on request from Muse.

BACKGROUND
The app declares audio and VoIP background modes for active calls. Ordinary gadget operation requires the app to be visible; iOS can suspend it when it goes into the background.

ENCRYPTION
The app uses standard algorithms through Apple's CryptoKit and system TLS, and contains no proprietary encryption.

PURCHASES
Paid download. There are no in-app purchases, subscriptions, advertising SDKs or cross-app tracking. Optional first-party testing statistics and crash diagnostics are disclosed in the consent prompt and privacy policy.

## Xcode mapping

- `CFBundleDisplayName`: `Pal Again`
- App icon set: `AppIcon`
- Current internal target and scheme: `MuseGadgetLegacy`
- Current bundle identifier: `com.exrector.MuseGadgetLegacy`

The internal target, scheme and bundle identifier intentionally remain unchanged during device development so an installed build keeps its Keychain credentials and pairing. App Store Connect owns the final store name and subtitle; before TestFlight, decide whether to keep the existing bundle identifier or perform one final migration to `com.exrector.palagain`.

## Artwork

The App Store icon is a 1024×1024 opaque PNG showing a loyal dog carrying a generic apple. The fruit is original artwork and does not reproduce Apple's corporate logo.

## Archived TestFlight "What to Test" (2.1)

If you enjoy Pal Again, please share it with your friends, family, and colleagues:
• App Store: https://apps.apple.com/us/app/pal-again/id6830354776
• TestFlight (beta): https://testflight.apple.com/join/C3nYXZ7W
• GitHub (source code): https://github.com/exrector/muse-gadget-ios

This is our biggest update yet — your Meta Muse gadget goes to the next level:

• Live voice & video calls with Muse's talking avatar, full-duplex dialogue (interrupt anytime), voice hang-up, and live call transcripts right in chat.
• Local "Hey Muse" wake word on the main screen — processed entirely on device.
• Apple Health (read & write): ask Muse about steps, sleep stages, heart rate, weight, vitals, nutrition, or workouts — and tell Muse to log weight, water, blood pressure, meals, symptoms, sleep, or workouts.
• Apple Home (iOS/iPadOS 16.2+): control lights, outlets, climate, scenes, and automations by voice or chat.
• Direct Apple Calendar & Reminders, smart timers, inline photos/PDFs with Share/Save, animated thinking bubble in chat, and full support for 5 languages (EN, RU, ES, JA, ZH-Hans).
• Optimized for almost any Apple device running iOS/iPadOS 15+ (iPhone, iPad, and iPod touch).

## Archived What's New (2.1 / App Store)

This is our biggest update yet — your Apple device becomes a next-level Muse AI gadget:

• Live voice & video calls with Muse's talking avatar, full-duplex dialogue (interrupt anytime), voice hang-up, and live call transcripts right in chat.
• Local "Hey Muse" wake word on the main screen — processed entirely on device.
• Apple Health (read & write): ask Muse about steps, sleep stages, heart rate, weight, vitals, nutrition, or workouts — and tell Muse to log weight, water, blood pressure, meals, symptoms, sleep, or workouts.
• Apple Home (iOS/iPadOS 16.2+): control lights, outlets, climate, scenes, and automations by voice or chat.
• Direct Apple Calendar & Reminders, smart timers, inline photos/PDFs with Share/Save, animated thinking bubble in chat, and full support for 5 languages (EN, RU, ES, JA, ZH-Hans).
• Optimized for almost any Apple device running iOS/iPadOS 15+ (iPhone, iPad, and iPod touch).

## App Review Notes (Permissions & SDK Alignment)

Every iOS permission listed in Info.plist (Camera, Microphone, Location, Motion, Bluetooth, Local Network, Calendar, Reminders, Notifications, Apple Home, Apple Health) is strictly optional. None are requested at launch; each stays disabled until the user explicitly enables it in Settings or invokes a feature that needs it. This comprehensive set of optional permissions allows an iPhone, iPad, or iPod touch to act as a full-featured physical gadget in full alignment with Meta's open-source Muse Gadget SDK, and includes companion capabilities comparable to the official Meta Muse app. All HealthKit, HomeKit, and device commands work only while Pal Again is active in the foreground and under explicit owner control.
