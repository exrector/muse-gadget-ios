# Muse Gadgets for Apple — Pal Again & Pal Mac Again

Native Swift clients with publicly available source for [Muse Gadgets](https://gadgets.muse.ai/) by **Cognitive Labs** — one repository, shared Noise/BLE/Voice core, two independent Apple apps:

| App | Platform | Version | Status | Documentation |
|---|---|---|---|---|
| **Pal Again** | iPhone, iPad, iPod touch (iOS/iPadOS 15+) | 2.2 | [App Store](https://apps.apple.com/us/app/pal-again/id6830354776) · [TestFlight (iOS/iPadOS 16+)](https://testflight.apple.com/join/C3nYXZ7W) | [User Guide](Docs/USER-GUIDE.md) · [на русском](Docs/USER-GUIDE.ru.md) |
| **Pal Again for macOS** | macOS 12+ (Apple Silicon & Intel) | 1.0.1 Direct · 1.0 App Store | [TestFlight](https://testflight.apple.com/join/C3nYXZ7W) · [Direct source](MacApp/) | [User Guide (EN)](MacApp/USER-GUIDE.md) · [Техническая документация (RU)](MacApp/README.md) |

> **License at a glance (original Pal Again material)**
>
> - **Allowed:** personal, noncommercial study, self-builds, modifications and noncommercial sharing under the license.
> - **Prohibited:** selling or commercially exploiting the project, and using its protected material with AI, including training, without exrector's separate written authorization.
> - **Need permission?** Contact [support@exrector.com](mailto:support@exrector.com). Anthropic is excluded. Read the [full terms](LICENSE) and [licensing scope](LICENSE-SCOPE.md); upstream material retains its own licenses.

---

## Pal Again for macOS

<p align="center">
  <img src="Docs/images/macos-pal-again.png" width="760" alt="Pal Again for macOS — floating avatar, compact chat and settings">
</p>

**A native floating desktop companion for Muse on macOS (Apple Silicon & Intel, macOS 12 Monterey through macOS 26 Tahoe), available in two editions from the same codebase:**

- **Mac App Store / TestFlight Edition (App Sandbox):** safe sandboxed build with **19 procedural skins** (including the new **Floating Square** spatial-glass tile), compact floating chat, dedicated visual Bluetooth pairing window (with `api.muse.ai` reachability check and countdown), live voice/video calls, on-device **"Hey Muse"**, Screen Marker docking, lossless Drag & Drop file exchange (`≤ 2 MB` direct + automatic lossless `file.read_chunk` with SHA-256 for larger files, up to `128 MB` VM→Mac downloads via `display.draw_file`), `camera.capture`, `screen.capture`, `call.status` & `device.health`, `app.list`/`app.open`, `timer.set`/`list`/`cancel`, `audio.devices`, `display.info`, `downloads.list`, user-selected folder access (`fs.roots`, `fs.list`, `fs.read`, `fs.write`, `fs.mkdir`, `fs.move`, `fs.delete`, `fs.search`), Apple Shortcuts (`shortcuts://`), Calendar, Reminders, Contacts, Notifications, built-in **Doctor** diagnostics, and OS-version-aware Privacy & Security permission checks.
- **Direct / Power Edition (build from source, no App Sandbox):** everything above **plus**:
  - **Computer Use Engine:** `computer.status`, `computer.move`, `computer.click`, `computer.drag`, `computer.scroll`, `computer.type`, `computer.key`, `computer.inspect`, `computer.action` via macOS Accessibility + CoreGraphics (opt-in toggle in Settings).
  - **System & Automation:** `system.run` (`/bin/zsh` with approval), `applescript.run` (`osascript` with approval), `app.quit`, `window.list`, full CLI `shortcuts.list` / `shortcuts.run`, `audio.volume`, `media.control`.
  - **Always-On & Extensibility:** `LaunchAgent` auto-start with optional crash **KeepAlive** (works even on macOS 12 Monterey), local Unix socket CLI (`~/Library/Application Support/PalAgain/pal-send`) so any script or app can send messages to Muse, and user-defined **Custom JSON Commands** (`~/Library/Application Support/PalAgain/commands.json`) without recompiling the app.
  - **Distribution** — GitHub releases provide source code for local builds. Maintainer-signed Direct installers are no longer distributed through GitHub.

See [`MacApp/USER-GUIDE.md`](MacApp/USER-GUIDE.md) and [`MacApp/README.md`](MacApp/README.md) for setup, skins, permissions and build instructions.

---

## Pal Again for iOS and iPadOS

### **FOR OLD, OUTDATED iPhone, iPad, AND iPod touch MODELS**

**Pal Again turns an unused iPhone, iPad, or iPod touch into a Muse AI gadget — just like the ESP32 and Raspberry Pi devices from [Muse Gadgets](https://gadgets.muse.ai/), without extra hardware. It also works on newer compatible Apple devices.**

#### Modern

<p align="center">
  <a href="Docs/images/modern-iphone-6s-portrait.png"><img src="Docs/images/modern-iphone-6s-portrait.png" width="12%" alt="Modern on iPhone 6s in portrait with the Online status"></a>
  <a href="Docs/images/modern-iphone-6s-landscape.png"><img src="Docs/images/modern-iphone-6s-landscape.png" width="39%" alt="Modern on iPhone 6s in landscape with the Online status"></a>
  <a href="Docs/images/modern-ipad-6-portrait.png"><img src="Docs/images/modern-ipad-6-portrait.png" width="16%" alt="Modern on iPad (6th generation) in portrait with the Listening for Hey Muse status"></a>
  <a href="Docs/images/modern-ipad-6-landscape.png"><img src="Docs/images/modern-ipad-6-landscape.png" width="29%" alt="Modern on iPad (6th generation) in landscape with the Listening for Hey Muse status"></a>
</p>

<p align="center"><sub>iPhone 6s · iPad (6th generation) · Tap a screenshot to view it at full resolution.</sub></p>

#### Classic

<p align="center">
  <a href="Docs/images/ad_pal_again.mp4"><img src="Docs/images/ad_pal_again.gif" width="10%" alt="Pal Again demo"></a>
  <a href="Docs/images/iphone-6s-1.jpg"><img src="Docs/images/iphone-6s-1.jpg" width="6%" alt="Pal Again chat and timer on iPhone 6s (portrait)"></a>
  <a href="Docs/images/iphone-6s-2.jpg"><img src="Docs/images/iphone-6s-2.jpg" width="18%" alt="Pal Again chat and timer on iPhone 6s (landscape)"></a>
  <a href="Docs/images/iphone-6s-3.jpg"><img src="Docs/images/iphone-6s-3.jpg" width="18%" alt="Pal Again live call on iPhone 6s (landscape)"></a>
  <a href="Docs/images/iphone-6s-4.jpg"><img src="Docs/images/iphone-6s-4.jpg" width="6%" alt="Pal Again on iPhone 6s"></a>
  <a href="Docs/images/ipad-6-1.jpg"><img src="Docs/images/ipad-6-1.jpg" width="14%" alt="Pal Again live call and chat on iPad 6th gen (landscape)"></a>
  <a href="Docs/images/ipad-6-2.jpg"><img src="Docs/images/ipad-6-2.jpg" width="8%" alt="Pal Again live call and timer on iPad 6th gen (portrait)"></a>
  <a href="Docs/images/ipad-6-3.jpg"><img src="Docs/images/ipad-6-3.jpg" width="14%" alt="Pal Again live call with timer on iPad 6th gen (landscape)"></a>
</p>
<p align="center"><sub>Promo preview (<a href="Docs/images/ad_pal_again.mp4">MP4</a>) · iPhone 6s with iOS 15 · iPad (6th generation) with iPadOS 17 · Tap a screenshot to view it at full resolution.</sub></p>

> **Make Old Devices Smart Again.**

- **Stable: [Pal Again on the App Store](https://apps.apple.com/us/app/pal-again/id6830354776)** — a one-time $1 purchase, with automatic updates.
- **Beta: [Pal Again on TestFlight](https://testflight.apple.com/join/C3nYXZ7W)** — free, with early access to new features and fixes. It replaces the App Store build on that device; you can switch back at any time. New TestFlight installations require iOS/iPadOS 16 or newer. For devices on iOS/iPadOS 15 (including iPhone 6s), use the App Store version or build from source. Existing TestFlight installations are subject to Apple’s build expiration and availability rules.
- **Source available:** [Build it yourself](Docs/BUILDING.md) with a Mac, Xcode, your own Apple team and bundle ID.

## Features — version 2.2

Turn your device into a screen, microphone, speaker, camera, health, smart-home and sensor companion for Muse.

- **Two Interface Modes — Classic & Modern (iPhone & iPad):** choose your preferred layout in **Settings → Interface** (locked during active calls to prevent accidental switches):
  - **Classic:** avatar and full chat side by side (or stacked in portrait), ideal for long conversations, cards and media browsing.
  - **Modern:** a full-screen avatar with call status, optional server-provided call captions, and customizable clock (toggle **Show clock**, typeface, 12/24 h format, automatic or custom digit color, independent portrait/landscape settings, and long-press on the clock to resize with `−` / `+`). The main control bar contains Call / Hang up, Microphone, Hey Muse, Speaker, Chat and Settings. Open chat over the avatar to read or type without leaving the call.
- **Live voice & video calls:** hands-free calls with Muse's talking avatar, independently configurable voice and video, independent speaker mute and video hide controls, automatic Picture in Picture on supported configurations (disabled on iPhone 6s), CallKit and real-time 48 kHz audio for continuity when switching apps or running Siri Shortcuts, full-duplex voice interruption, voice hang-up, live chat transcripts, swipe-down to chat on iPhone with a green return banner, and App Intents support on iOS 16+.
- **Local "Hey Muse" wake word:** start a live call from the main screen. Wake-word recognition stays entirely on-device before any audio is sent.
- **Rich chat & media:** text, photos, documents, voice notes, PDFs and workspace files; native QuickLook preview, Share, Save and Markup; deduplicated media attachments; an animated thinking bubble driven by server status; encrypted offline voice-note queue; and a color-highlighted chat switcher with server history sync on switch, a red indicator when Main Chat is active, and local removal of unused side chats.
- **Apple Health (iOS 15+ / iPadOS 17+):** read activity, steps, workouts, sleep stages, heart rate, resting HR, HRV, body measurements, weight, blood pressure, SpO2, temperature, glucose, nutrition, hydration, symptoms and profile; log entries and delete entries created by Pal Again.
- **Apple Home (iOS/iPadOS 16.2+):** discover and control lights, outlets, switches, climate, scenes and automations by voice or chat. Locks, garage doors and security systems require on-device tap confirmation.
- **Calendar & Reminders:** read and create Apple Calendar events and Reminders directly via EventKit, plus timers and notifications.
- **Living avatar & widgets:** Muse's face and name sync automatically after pairing. Home Screen and Lock Screen widgets in supported sizes show its picture, name, current card and running timer.
- **Native device commands:** screen captions and cards, speech, vibration/haptics, flashlight, brightness, camera with EXIF/GPS removed, location, motion and barometer sensors, clipboard and device health.
- **Apple Shortcuts & local network:** queued Shortcut runs, network discovery and local HTTP requests, with on-device approval for Shortcut runs and local requests.
- **Chat history sync:** iCloud across devices on the same Apple ID; optional encrypted peer-to-peer Wi-Fi chat sync across different Apple IDs (off by default).
- **Guided five-step setup, Reset App, Light/Dark Mode** (the first few Light/Dark switches download and cache separate avatar animation packs locally, so they may take a moment; once cached, theme switching is instant) and eleven languages: English, Russian, Spanish, Japanese, Simplified Chinese, Traditional Chinese, Korean, German, French, Brazilian Portuguese and Italian, including localized permission prompts.

> **Calls depend on your Muse account.** Meta controls availability. If the official Muse phone app has no call button (circled below), gadget calls will fail (HTTP 404) until Meta enables calls on your account. Chat, photos, voice notes and commands continue to work. See [muse-gadget-sdk#310](https://github.com/facebookincubator/muse-gadget-sdk/issues/310).
>
> <p align="center">
>   <img src="Docs/images/muse-call-button.jpg" width="440" alt="Call button in the official Muse app — required for live calls to work in Pal Again">
> </p>

> **NO MUSE SPACES INTEGRATION (AND WHY):** **Pal Again does not support Meta Muse Spaces, and we will not add a workaround via shared links.**
> - **`muse-gadget-sdk` has no Spaces API:** gadget tokens and pairing do not grant access to private Spaces, their list, or their data.
> - **Share links are not live dashboards:** sharing creates a separate public copy without authentication that anyone with the link can view, and it does **not** auto-update (it only refreshes manually via *Sync updates* in the official Muse app).
> - **If Meta adds official private Spaces support to `muse-gadget-sdk`, we can revisit it.** Until then, Muse can send data, cards, or files directly to the gadget.
>
> **НЕТ ИНТЕГРАЦИИ С MUSE SPACES:** `muse-gadget-sdk` не даёт доступа к приватным Spaces, а публичная ссылка — это не живой дашборд: её может открыть любой без авторизации, и обновляется она только вручную (*Sync updates*).

## DockKit — SUPER MEGA PRE-ALPHA · СУПЕР-МЕГА-ПРЕ-АЛЬФА

> **Optional experimental iPhone alpha feature.** A motorized stand can move the phone. Check clearance and cable slack before enabling it. Support varies by stand, firmware and iOS version.

<p align="center">
  <a href="Docs/images/dockkit/flow-2-pro-portrait.jpg"><img src="Docs/images/dockkit/flow-2-pro-portrait.jpg" width="32%" alt="Pal Again on Insta360 Flow 2 Pro in portrait"></a>
  <a href="Docs/images/dockkit/flow-2-pro-landscape.jpg"><img src="Docs/images/dockkit/flow-2-pro-landscape.jpg" width="32%" alt="Pal Again on Insta360 Flow 2 Pro in landscape"></a>
</p>


https://github.com/user-attachments/assets/ed115a57-4b05-49c5-91c8-28eef7594fac


<p align="center"><sub>Portrait · ▶ Hey, let's get me some legs! (MP4, with sound) · Landscape<br>Real iPhone 15 Pro Max and Insta360 Flow 2 Pro hardware.</sub></p>

Mount your iPhone on a compatible stand and open **Settings → Enable DockKit**. The switch stays gray until Pal Again detects a docked accessory for the first time. The app remembers this locally, even if Settings was closed. You can then turn DockKit on or off at any time, including after disconnecting the stand or restarting the app. Discovery alone does not start the camera or move the stand. The stand’s physical tracking button can pause tracking independently.

- **iPhone, iOS 17+** — local front-camera following while Pal Again is active, even outside a call. DockKit is off by default and independent of Hey Muse and microphone mute.
- **iPhone, iOS 18+** — Muse can check status, turn or hold the stand, find a person, select a subject, perform gestures, save directions for the session and measure center depth. Detailed telemetry requires a separate opt-in. Local search sends no photos. An explicit `dock.inspect` request sends one front-camera JPEG to Muse.
- **Test hardware** — iPhone 15 Pro Max with Belkin Auto-Tracking Stand Pro (MMA008, firmware 2.10.8) and Insta360 Flow 2 Pro (5.50.80). The two stands have different limits. On Flow, one 120° sweep detected a person but did not confirm centering. The latest switch behavior still needs hardware verification.
- **Experimental alpha controls** — reusable motion programs, measured fast turns, native gestures, Follow handoff, optional local RGB/depth perception and compatible Flow 2 Pro orientation/Roll controls. Always use the discovery and limits reported by the actual device. Laboratory-only probes remain separate; autonomous room mapping is a research project.

[DockKit guide](Docs/DOCKKIT-GUIDE.md)

## A new role for an old device

- **Parents, grandparents and adult family members:** give someone a familiar device for everyday questions, voice notes and tasks, using their own Muse account and SDK token. They can share conversations with you if they want help.
- **Shared spaces:** put a gadget connected to your own account in the kitchen, study or workshop for shopping ideas, plans and notes.
- **Personal gadgets:** keep one by your desk, another by your bed and another in your workshop, each with its own Side Chat.

### Main Chat & Side Chats

Organize conversations by person, topic or device. Tap the chat-bubble button beside Muse's name (a red badge marks when **Main Chat** is active) to open the chat switcher—the chat bound to this device is highlighted, unused local chats can be removed directly, and switching chats syncs recent server history. Choose **New Chat** and send the first message to create a Side Chat, or use **Connect Chat** to attach an existing conversation. See the [user guide](Docs/USER-GUIDE.md#main-and-side-chats).

**Privacy:** Side Chats are conversation threads, not separate accounts or private spaces. Explain that shared-account conversations may be visible to the account holder and obtain consent. Use each account holder's own credentials and SDK token. Muse is for users aged **18 and over**; Pal Again is not a parental-control or covert-monitoring tool.

## Requirements & quick start

- iPhone, iPad or iPod touch running **iOS/iPadOS 15 or newer**.
- A separate phone with the Muse app for Bluetooth pairing (a phone cannot discover itself).
- An [SDK token](https://gadgets.muse.ai/settings/sdk-tokens) from Muse Gadgets. One token can serve multiple gadgets.

> **Sound on old iPhones:** iPhone 6s / 6s Plus and older have no stereo speakers. On speakerphone, all sound comes from the single bottom speaker on the bottom-right edge of the case; the earpiece works only in regular ear-to-phone mode. Stereo speakers — the earpiece paired with the bottom speaker, including on speakerphone — arrived with iPhone 7. So on the oldest devices, expect mono sound from one speaker; for louder or fuller audio, use external speakers or Bluetooth audio devices.

1. Install Pal Again using one of the options above.
2. Follow the in-app setup: enter your token, grant permissions, confirm Wi-Fi and start pairing.
3. On your main phone, open Muse → Settings → Devices, enable Developer Mode, tap **+** and select the `MuseGadgetXXXXXX` name shown on your gadget.

See the [user guide](Docs/USER-GUIDE.md) for detailed instructions.

### Pair Pal Again and Muse on the same iPhone (experimental)

The optional [Pal Phone Pair helper](Tools/PhonePair/README.md) uses a trusted Mac as a temporary Bluetooth peripheral. It requires a **Debug build** on an unpaired iPhone. The App Store and TestFlight builds do not accept this handoff. Enter the SDK token only at the hidden prompt or use the Mac Keychain option. Keep pairing files, device identifiers and Terminal output private.

## How it works

Pal Again is an independent, native Swift port of Meta's [official Muse Gadget SDK](https://github.com/facebookincubator/muse-gadget-sdk) for ESP32 and Linux. Muse uses Bluetooth for encrypted gadget pairing. The optional DockKit integration also uses a local accessory connection, and the optional alpha includes compatible stand-specific controls. Laboratory diagnostics are not part of the ordinary user feature. The gadget then discovers its Muse VM through the API, opens an encrypted Noise session and registers its supported commands with `link.register`. Connected status appears only after server acknowledgment. Daily use works over Wi-Fi without the pairing phone nearby; chat, media and commands use the same session.

Tokens and device credentials are stored in the iOS Keychain, and the device's stable identity is backed up across `UserDefaults`, Keychain and Application Support. Never commit or publish them. Instead of a shell or `system.run`, Pal Again uses an explicit allowlist of native iOS commands with on-device permissions and approval for new protected access.

Pal Again keeps the screen awake by default and reconnects automatically when the network changes or drops. Widgets display the latest published content.

## Compatibility & current status

Tested on **iPhone 6s (2015, iOS 15.8.8)** and **iPad 6th generation (2018, iPadOS 17.7.11)** — the oldest devices available for testing, not a known compatibility limit.

Real-device checks cover pairing, connection, token rotation, reconnection, text and media chat, voice notes and offline queue, chat history, camera, live calls, wake word, Apple Health, Apple Home, Calendar and Reminders, timers and notifications, LAN discovery, Shortcuts, thinking bubble, haptics and Reset App. Long-running stability has not yet been established.

Currently unsupported: spoken replies to text messages, photo sync, SSH, WebSocket, MQTT, UDP and SSDP for local devices.

Please [report device compatibility](https://github.com/exrector/muse-gadget-ios/issues) with your model, OS version and steps tried, even when everything works. Never include your SDK token.

## Documentation

| Document | For |
|---|---|
| [Project overview (RU)](Docs/PROJECT.ru.md) | Architecture, platform differences and integration checks |
| [DockKit](Docs/DOCKKIT-GUIDE.md) | Stand setup, tested hardware, commands and experimental limits |
| [User guide (iOS/iPadOS)](Docs/USER-GUIDE.md) ([на русском](Docs/USER-GUIDE.ru.md)) | Setting up and using Pal Again on iPhone & iPad |
| [User guide (macOS)](MacApp/USER-GUIDE.md) ([на русском](MacApp/README.md)) | Setting up and using Pal Again for macOS |
| [Building and installing](Docs/BUILDING.md) | Getting the app onto your device |
| [What to say to Muse](Docs/VOICE-COMMANDS.md) ([на русском](Docs/VOICE-COMMANDS.ru.md)) | Voice/text examples, what Pal Again does, platform and permission requirements |
| [Command reference](Docs/COMMANDS.md) | Supported commands, parameters and errors |
| [Changelog](CHANGELOG.md) | Version changes |
| [Security](SECURITY.md) | Secrets, command boundaries and pairing limits |
| [Testing](Docs/TESTING.md) | Beta testing and device-specific reports |
| [Contributing](CONTRIBUTING.md) | Help improve Pal Again |
| [Privacy policy](PRIVACY.md) | Local and transmitted data |

## Source & license

`Vendor/muse-gadget-sdk` is a pinned submodule of the official SDK. The Linux Python package is not embedded in the app.

```sh
git clone --recurse-submodules https://github.com/exrector/muse-gadget-ios.git
```

[![Pal Again licensing: Noncommercial and No AI](https://img.shields.io/badge/Pal_Again-Noncommercial%20%7C%20No%20AI-red.svg)](LICENSE-SCOPE.md)

Original Pal Again material (including `MacApp/` and `DiagnosticsBackend/`) is source-available under the [Pal Again Noncommercial and No AI License 1.0](LICENSE), as described in the [licensing scope](LICENSE-SCOPE.md). Personal study, self-builds and noncommercial modification and redistribution are welcome under these terms. **Commercial use and AI processing of protected Pal Again material are prohibited under the public license.** Only exrector, as the rights holder, may grant a separate exception through express written authorization. No such exception is available to Anthropic or the other excluded parties defined in the license. See the [AI and text/data mining reservation](AI-POLICY.md). Earlier grants remain valid under their original terms. Upstream and other excluded files retain their existing terms and [notices](NOTICE). Muse and related marks belong to their respective owners. See also [file-level licensing metadata](REUSE.toml), [brand guidelines](TRADEMARKS.md), and [media rights](ASSET-RIGHTS.md). For examples and to request individual permission, see [permission requests](LICENSE-SCOPE.md#permission-requests). Muse service and token access are governed separately by the [Muse Gadget SDK Token Terms](https://gadgets.muse.ai/sdk-terms).

## Support development

The App Store purchase provides a ready-to-use signed build and supports independent development, compatibility testing and the Apple Developer Program (about $100/year). It does not purchase access to Muse; users supply their own SDK tokens. Anyone may inspect or build the public source under the applicable terms. New copyrightable contributions require explicit acceptance of the [contributor agreement](CONTRIBUTOR-AGREEMENT.md).

A personal thank-you to everyone who's bought the ready-to-install version of [Pal Again on the App Store](https://apps.apple.com/us/app/pal-again/id6830354776) for about a dollar. I know some of you still use the TestFlight beta or build the app yourselves, and you bought it anyway just to support my work. That means a lot to me. It tells me this project is useful to someone besides me, and it makes me want to keep building it and finding new jobs for old devices.

You can also leave a tip on [Buy Me a Coffee](https://buymeacoffee.com/exrector):

<p>
  <a href="https://buymeacoffee.com/exrector" target="_blank">
    <img src="https://cdn.buymeacoffee.com/buttons/v2/default-yellow.png" alt="Buy Me A Coffee" height="44">
  </a>
</p>
