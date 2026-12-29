# Pal Again — App Store metadata

The App Store listing starts in English. A Russian listing can follow in a later version.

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

Give an older iPhone, iPad, or iPod touch a new job as a gadget for your Muse: live voice & video calls, Hey Muse, Apple Health, Apple Home, chat, camera, and sensors. Open source, no ads or subscriptions.

## Keywords

`gadget,sdk,ai,assistant,companion,old,device,reuse,voice,chat,avatar,widget,open source,legacy`

## Description

Pal Again gives an older iPhone, iPad, or iPod touch a new job: a gadget for your Muse, with a screen, microphone, speaker, camera and sensors.

WHAT THIS APP IS

Muse can work with physical gadgets, and the open-source Muse Gadget SDK defines how they connect. The SDK includes clients for ESP32 boards and for Linux. Pal Again is an independent implementation of the same protocol for iOS and iPadOS: it pairs the same way, connects the same way and answers the same kind of commands. The gadget is a device you already own, with no soldering and no terminal.

Pal Again is a client. Your assistant, your account and your conversations live with Muse. The app gives your assistant a place on your device to see, hear and speak.

WHAT IT DOES

• An avatar with your assistant's own face and name, moving as it listens, thinks and speaks
• Text chat, photos and voice notes
• Speech through the device's speaker
• Cards and captions on screen, and widgets in every size your device offers
• Commands Muse can use: camera, location, motion sensors, vibration, flashlight, screen brightness and device status
• Apple Shortcuts and local-network devices, each allowed by a tap on the device
• An explicit list of commands. iOS has no shell, so Muse cannot run arbitrary code or read arbitrary files

WHAT YOU NEED

• A different phone with the Muse app and Developer Mode. A phone running Muse cannot be its own gadget
• Your own SDK Token from gadgets.muse.ai. Pal Again does not include one
• The app open on screen. iOS suspends apps in the background, so the connection lasts about half a minute after you leave, and comes back by itself when you return. A stand and a charger suit it well

Confirmed on iPhone 6s with iOS 15.8.8 and iPad (6th generation) with iPadOS 17.7.11, the oldest devices we have to test on. It can be installed on iPhone, iPad, and iPod touch running iOS or iPadOS 15 or later, so other devices may work as well. We would love to hear how yours does.

YOUR DATA

Pal Again has no sign-up, advertising SDK or cross-app tracking. Like a physical gadget built with the SDK, it talks directly to your Muse, and feature data goes there only when you or Muse use a feature. A physical gadget has its camera, microphone and sensors built in. Here iOS asks your permission first, and each feature stays off until you allow it. After that, your Muse can use it while the app is open on screen. Your token is kept in the iOS Keychain.

After pairing, the app asks once whether to send anonymous testing statistics: app-flow steps, features used, results and errors, device and app versions, and Apple MetricKit crash and hang reports. They never include chat text or call transcripts, tokens, names, files, photos or audio, and can be turned off in Settings.

WHY IT COSTS SOMETHING

This is a one-time purchase, with no subscription, advertising or in-app purchases. The code is open source and free: anyone can build it from GitHub and sign it with their own developer certificate. The price is for the ready-to-install version. It covers the Apple Developer membership, signed builds and App Store delivery, testing on older hardware, and continued work on fixes and new features.

OPEN SOURCE AND SUPPORT

Pal Again: github.com/exrector/muse-gadget-ios
Muse Gadget SDK: github.com/facebookincubator/muse-gadget-sdk

Found a bug? Use Send a Report in Settings, or write to support@exrector.com.

Pal Again is an independent community project. Muse and related marks belong to their respective owners.

## Version 2.0 additions

When 2.0 goes to the App Store, add to the description, after WHAT IT DOES, in capitals as the description's other headings, since the App Store shows no bold:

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
- Bluetooth: pairing only.
- Local network: finding devices and sending requests the person allows.
- Camera and microphone: photos and voice notes the person sends, and commands from Muse while the app is open.
- Location: identifying the Wi-Fi network during pairing, and commands from Muse while the app is open.
- Motion: a short sensor reading on request from Muse.

BACKGROUND
The app declares no background modes and works only while it is open.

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

## TestFlight "What to Test" (2.1)

If you enjoy Pal Again, please share it with your friends, family, and colleagues:
• App Store: https://apps.apple.com/us/app/pal-again/id6830354776
• TestFlight (beta): https://testflight.apple.com/join/C3nYXZ7W
• GitHub (open source): https://github.com/exrector/muse-gadget-ios

This is our biggest update yet — your Meta Muse gadget goes to the next level:

• Live voice & video calls with Muse's talking avatar, full-duplex dialogue (interrupt anytime), voice hang-up, and live call transcripts right in chat.
• Local "Hey Muse" wake word on the main screen — processed entirely on device.
• Apple Health (read & write): ask Muse about steps, sleep stages, heart rate, weight, vitals, nutrition, or workouts — and tell Muse to log weight, water, blood pressure, meals, symptoms, sleep, or workouts.
• Apple Home (iOS/iPadOS 16.2+): control lights, outlets, climate, scenes, and automations by voice or chat.
• Direct Apple Calendar & Reminders, smart timers, inline photos/PDFs with Share/Save, animated thinking bubble in chat, and full support for 5 languages (EN, RU, ES, JA, ZH-Hans).
• Optimized for almost any Apple device running iOS/iPadOS 15+ (iPhone, iPad, and iPod touch).

## What's New (2.1 / App Store)

This is our biggest update yet — your Apple device becomes a next-level Muse AI gadget:

• Live voice & video calls with Muse's talking avatar, full-duplex dialogue (interrupt anytime), voice hang-up, and live call transcripts right in chat.
• Local "Hey Muse" wake word on the main screen — processed entirely on device.
• Apple Health (read & write): ask Muse about steps, sleep stages, heart rate, weight, vitals, nutrition, or workouts — and tell Muse to log weight, water, blood pressure, meals, symptoms, sleep, or workouts.
• Apple Home (iOS/iPadOS 16.2+): control lights, outlets, climate, scenes, and automations by voice or chat.
• Direct Apple Calendar & Reminders, smart timers, inline photos/PDFs with Share/Save, animated thinking bubble in chat, and full support for 5 languages (EN, RU, ES, JA, ZH-Hans).
• Optimized for almost any Apple device running iOS/iPadOS 15+ (iPhone, iPad, and iPod touch).

## App Review Notes (Permissions & SDK Alignment)

Every iOS permission listed in Info.plist (Camera, Microphone, Location, Motion, Bluetooth, Local Network, Calendar, Reminders, Notifications, Apple Home, Apple Health) is strictly optional. None are requested at launch; each stays disabled until the user explicitly enables it in Settings or invokes a feature that needs it. This comprehensive set of optional permissions allows an iPhone, iPad, or iPod touch to act as a full-featured physical gadget in full alignment with Meta's open-source Muse Gadget SDK, and includes companion capabilities comparable to the official Meta Muse app. All HealthKit, HomeKit, and device commands work only while Pal Again is active in the foreground and under explicit owner control.
