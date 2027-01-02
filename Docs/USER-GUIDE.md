# User guide

> **What can I ask Muse to do?** See the [voice and text command guide](VOICE-COMMANDS.md) for examples and platform requirements.

Muse Gadget turns an iPhone or iPad you no longer use every day into a gadget for your Muse: a screen, microphone, speaker, camera and set of sensors that Muse can use, plus a chat you can type or talk into.

Pal Again follows the language and Light/Dark appearance selected in iOS. Version 2.2 includes English, Russian, Spanish, Japanese, Simplified and Traditional Chinese, Korean, German, French, Brazilian Portuguese and Italian; you can override the language for Pal Again in iOS Settings without changing the language of the whole device. [Руководство на русском](USER-GUIDE.ru.md).

> **Light & Dark avatar caching:** Pal Again stores separate local caches for light and dark avatar animations. The first few times you switch between Light and Dark Mode (or automatic system appearance changes), it downloads and prepares the matching animation pack, so the switch may take a moment. Once both caches are saved on device, switching themes happens instantly.

Install from the [App Store](https://apps.apple.com/us/app/pal-again/id6830354776) (iOS/iPadOS 15+), join the [TestFlight beta](https://testflight.apple.com/join/C3nYXZ7W) (new installations require iOS/iPadOS 16+), or [build it yourself](BUILDING.md) on a Mac. **On iOS/iPadOS 15, including iPhone 6s, use the App Store version or a self-built copy.** This guide includes features introduced in version 2.0 and later; a beta build replaces the stable installation on that device.

## What you need

- **A gadget:** an iPhone or iPad with Bluetooth. Confirmed so far on iPhone 6s with iOS 15.8.8 and iPad (6th generation) with iPadOS 17.7.11, the oldest devices we have to test on. The app can be installed on iOS or iPadOS 15 or newer, so you can try other devices. Whether it works or not, please tell us in [GitHub Issues](https://github.com/exrector/muse-gadget-ios/issues) with the device model and system version, and we will add it.
- **A main phone** with the Muse app, signed in to your Muse account. This has to be a different device: a phone running the Muse app cannot add itself as a gadget, because it does not see its own Bluetooth signal.
- **An SDK Token** from [gadgets.muse.ai](https://gadgets.muse.ai/settings/sdk-tokens), under Account > SDK tokens. It looks like `mgst_…`. Read the [SDK token terms](https://gadgets.muse.ai/sdk-terms) before you use it.

One token works for several gadgets. Muse shows each as a separate device.

> **Sound on old iPhones:** iPhone 6s / 6s Plus and older have no stereo speakers. On speakerphone, all sound comes from the single bottom speaker on the bottom-right edge of the case; the earpiece works only in regular ear-to-phone mode. Stereo speakers — the earpiece paired with the bottom speaker, including on speakerphone — arrived with iPhone 7. So on the oldest devices, expect mono sound from one speaker; for louder or fuller audio, use external speakers or Bluetooth audio devices.

## Set up the gadget

Setup is five steps, and the app walks you through them.

1. **Welcome.** Tap through the introduction.
2. **Add your token.** Open **Get a key at gadgets.muse.ai**, copy your token, come back and tap **Paste from Clipboard**. The app stores the token in the iOS Keychain and clears it from the clipboard.
3. **Permissions.** Tap each one and answer the system prompt. Bluetooth and Local Network are needed for pairing. Without Local Network, local commands, device discovery, and direct Wi-Fi sync do not work. After the request the app shows **Allowed** or **Denied**; iOS provides no direct status API, so the app uses a Bonjour probe. The others enable the matching features, and you can leave them for later. If you grant a permission later, fully close Pal Again and open it again so permission-dependent services are reloaded.
4. **Wi-Fi.** The Wi-Fi name does not depend on Local Network permission. After Location is allowed, the app fills in the current network name when the build has the system Access Wi-Fi Information capability. If iOS still does not return it, type the name. It never asks for or stores your Wi-Fi password here. Tap **Save and continue to pairing**.
5. **Pair.** Tap **Start pairing** and keep this screen open. Then, on your main phone:
   1. Open Muse and go to Settings > Devices.
   2. Turn on Developer Mode.
   3. Tap **+** and choose the name shown on the gadget, `MuseGadgetXXXXXX`. Check that the last six characters match.

When Muse asks for a Wi-Fi network and shows only **Other**, enter the exact name of the network the gadget is on, and its password if asked. The app ignores what it receives there and keeps using the connection it already has.

The chat opens when pairing finishes, in a chat of the gadget's own named after it, such as "iPad DB2F" (2.0), so its conversation, calls and Muse's replies stay out of your main chat. Right after pairing the gadget sends one message there, "This is the chat of the gadget … (Pal Again)", which creates the chat in Muse and gives it a name that says what it is. Wait for **Connected to Muse VM** at the top before you try anything.

The gear at the top of every setup step opens Settings, including **Reset App** (2.0). If you opened the guide again from Settings and a pairing is already saved, **Back** at the top returns to the chat without changing anything (2.0).

## Interface modes: Classic & Modern

In **Settings → Interface**, you can switch between two full-featured layouts (switching is locked during an active call):

- **Classic:** shows Muse's avatar and the full chat side by side (or stacked in portrait), ideal for long text conversations, cards, and media attachments.
- **Modern:** gives the entire screen to Muse's living avatar and live video call in one seamless stage with zero layout shift:
  - **Top-left pill:** online status indicator (green/orange) and **Settings**.
  - **Live status pill:** displays what Muse is doing right now (*Connecting…*, *Thinking…*, *Listening for "Hey Muse"*, *Speaking*).
  - **Floating control bar** (bottom in portrait, right edge in landscape): **Call / Hang up**, **Microphone mute**, **Hey Muse**, **Speaker mute**, **Settings**, and **Chat overlay** — a draggable floating glass window on iPad or a compact half-screen translucent panel on iPhone so you can read or type without hiding the avatar. Tap empty space on the avatar to hide or show the controls. Use the chevron next to Close to expand the chat to the available height or restore its previous size.
  - **Clock:** shows the time over the avatar with its own settings in **Settings → Clock** — **Show clock** toggle, typeface, time format (system / AM/PM / 24 h), **Automatic color** (white digits on dark backgrounds, black on light ones; turns off automatically when you pick a custom color), and independent settings for portrait and landscape. Touch and hold the clock on the main screen to resize it with **−** and **+**.
  - On iPad, drag the chat window by its title bar.

[View Modern on iPhone 6s and iPad in portrait and landscape](../README.md#modern)

## Chat

**Share into Pal Again (experimental):** in Safari, Photos, Files or another app, select a single item and choose **Pal Again** in the iOS Share menu. Tap **Save to Pal Again**, then open Pal Again. Tap the shared-item banner, review the content and the named destination chat, and tap **Send** (or discard it). Nothing is transmitted by the extension. A single pending item expires after 24 hours; files are limited to 2 MB, and images up to 32 MB are downsampled before storing. This requires the app and extension to be signed for the same App Group. The DeviceTest variant does not share that group.

In either mode, tap **+**, choose a document up to 2 MB or a photo, then review the filename or thumbnail. Tap **Send** or **Cancel**. Your draft becomes the photo caption. Sending a document or cancelling leaves your draft in the text field.

The chat is the main screen. Messages you send here go into your main Muse chat, marked as coming from this device.

- **Text:** type and tap the arrow. While Muse works, you see a progress line.
- **Photos:** tap **+**, then **Take Photo** or **Choose from Photos**. Text you have already typed goes with the photo as its caption.
- **Voice notes:** use the microphone button, up to 40 seconds. You can choose how it works in Settings under **Voice recording**:
  - **Tap:** tap to start, tap again to send.
  - **Hold:** hold while you speak, release to send.

### Live calls with Muse

> **Calls depend on your Muse account.** Meta turns voice and video calls on or off for each account on its side, and can change that at any time. **If the Muse app on your phone has no call button, calls will not work on the gadget either**, and the gadget reports that Muse did not accept the call (HTTP 404). Chat, photos, voice notes and commands keep working. Pal Again cannot change this; calls return by themselves when Meta turns them back on. The same is reported for the SDK's own clients in [muse-gadget-sdk#310](https://github.com/facebookincubator/muse-gadget-sdk/issues/310).

New in 2.0, and marked Beta. Settings has two **independent** switches: **Live Voice Calls with Muse (Beta)** (audio-only call) and **Video Calls with Muse's Avatar (Beta)** (video call via Meta's media server). You can toggle each independently — enabling either one shows the phone button beside the microphone.

1. Tap the phone button. The gadget connects in a few seconds, and Muse says hello if **Muse Greets First** is on.
2. Speak. You do not need to hold anything. Muse answers in its own voice through the loudspeaker (real-time 48 kHz audio).
3. Tap **End Conversation** when you are done, or simply ask Muse by voice to end the call.

During the conversation:

- **Turn Microphone Off / Turn Microphone On** mutes or unmutes your mic; it stays synchronized with the round microphone button below Muse's avatar and name.
- **Interrupt** stops Muse's current answer. When **Full duplex — interrupt by voice (Beta)** is enabled in Settings, the microphone stays open while Muse speaks so you can interrupt by voice without tapping a button (works best with headphones; enables system echo cancellation on the speaker).
- The window shows what is happening: connecting, listening, thinking or speaking.

With **Video Calls with Muse's Avatar (Beta)** on, the conversation is a video call: Muse shows its face and its lips move with its voice, as in the Muse app (about 1 Mbit/s). With only voice calls on, the conversation is voice only, and the avatar plays its talking animation while Muse's voice is heard.

Running an Apple Shortcut from a live call briefly switches to the Shortcuts app. Pal Again registers the call with CallKit, waits for Muse to finish speaking before switching, keeps sending silent 20 ms Opus frames during the transition, and restores the call UI cleanly when returning. On iPhone, the approval prompt for a new Shortcut appears directly over the call screen. If a Shortcut itself plays or captures audio, iOS may still pause call audio briefly. Built-in native commands run without leaving the app.

On an iPad the call takes the avatar's square, with its buttons over the picture; Muse's card, picture and caption stay in view beside it. On an iPhone the call opens full-screen, and you can **swipe down** to view the chat, then tap the green **Muse call in progress — tap to return** banner at the top to jump back. During a video call, the Picture in Picture button moves Muse's talking avatar into the system floating window. PiP also starts automatically when you switch to another app if the device supports it. In both voice and video calls, your spoken sentences, Muse's replies, and attachments appear in the chat **in real time** as the conversation unfolds.

A conversation ends by itself after the configured silence timeout (configurable in Settings, 45 seconds by default) or after 15 minutes. **Call Again** starts a new one. The chat refreshes afterwards.

Voice notes are separate and keep working as before.

### When Muse takes long

If Muse is still working 20 seconds after taking your message, the gadget stops waiting and says so in the chat. You can keep writing. The answer appears in the chat when Muse finishes, even after newer messages. **Stop** does the same: Muse cannot be told to stop, so its answer may still arrive.

Photos, camera snapshots (including photos captured on Muse's command), and documents (PDFs, files, media) sent by Muse appear directly in the chat with QuickLook preview and saving. When Muse sends an interactive form or an unsupported widget, the gadget shows a short description and suggests opening it in the Muse app.

### Main and side chats

Tap the chat-bubble button beside the Muse name:

- **Main Chat** returns to the account's main conversation.
- **New Chat** prepares a separate side chat. Muse creates it when you send its first message.
- **Refresh Chats** reloads recent chats that the gadget credential is allowed to see.
- **Connect Chat** attaches a chat created in the main Muse app. Copy that chat's link in Muse, open **Connect Chat** in Pal Again, paste it, and optionally give it a local name.

A chat you delete in the Muse app leaves this list the next time the gadget connects or you tap **Refresh Chats**; if it was the gadget's own chat, the gadget starts a new one. Muse does not send the account's chat titles to gadget credentials. A connected chat therefore uses the local name you enter, or a short name made from its ID. You can rename it later by connecting the same link again and entering a name. There is no one-chat limit: every distinct chat link or ID becomes a separate entry. If the same chat is pasted twice, Pal Again opens the existing entry instead of duplicating it.

## What Muse can do with the gadget

Ask Muse in the chat, or from your main phone. If you have several gadgets, say which one you mean, such as "turn on the flashlight on the iPhone".

| Ask for | What happens |
|---|---|
| A caption or a card | Text appears on the gadget's screen |
| Show a picture | Muse saves it on its VM and it appears above the chat. Tap to enlarge it, or × to close it |
| Say something aloud | The gadget speaks through its speaker |
| Vibrate | iPhone vibrates. iPads have no vibration motor and report that |
| Flashlight | Turns on or off, where the device has one |
| Screen brightness | Changes the brightness |
| Take a photo | The rear camera takes a small photo |
| Where is it | Reports its location |
| Motion | Reports one reading, a short bounded series, or steps counted during a new 1–10 second foreground interval |
| Battery and system version | Reports device health |
| Run a shortcut | Runs an Apple Shortcut by name |
| Calendar and reminders | Muse can read and create them directly, without opening Shortcuts, after the matching permissions are granted |
| Start, end or mute a live call | Controls the current live call when the app is open and ready |
| Schedule a one-shot notification | Posts a system notification when notification permission is allowed |
| Put text on the clipboard | Copies short text to the iOS clipboard without reading it back |
| Find devices on my network | Lists devices that announce themselves on your Wi-Fi |
| Talk to a device on my network | Sends one web request to a device on your network |

**Keep Screen Awake** in Settings is enabled by default. A stand with a charger is useful for extended use. Pal Again reconnects automatically when needed. During an active call, CallKit supports audio continuity when switching apps, and a video call continues to show Muse's avatar in Picture in Picture.

### Home screen widget

Touch and hold an empty spot on the home screen, tap **+**, and choose **Pal Again**. Pick a size and tap **Add Widget**. Every size your device offers is there. On iPhone with iOS 16 or newer and iPad with iPadOS 17 or newer, you can also add it to the lock screen.

The widget shows Muse's picture, its name and the current card, and a timer on a card keeps counting. Tapping it opens the app. The picture does not move, because iOS does not let widgets play video. The widget shows what the app last gave it, and it does not keep the app awake or connected.

### If something goes wrong

**Send a Report** in Settings opens an email to [support@exrector.com](mailto:support@exrector.com) with the connection log, app version and device model. You can read it before sending, and it never includes your chat or tokens. For quick developer support with any issue or question, you can also email [support@exrector.com](mailto:support@exrector.com) directly (also linked in **Help** and **About** inside the app).

### Muse's avatar and name

There is nothing to do. When a gadget first connects, it shows a plain mark and the name «Muse» while it asks Muse for its avatar and name by itself. That request goes to your Muse chat once. The avatar and name then appear, usually within a few minutes, and the avatar moves as Muse listens, thinks and speaks.

Your other gadgets fetch the same files from a list Muse keeps on its VM when they connect, and new movements arrive the same way. Once a file has arrived, it plays without Muse.

To update it by hand, tap **Muse name and avatar** in Settings. **Remove Avatar** removes it from that gadget only, and it stays removed until you ask again.

### Apple Shortcuts

Muse can run shortcuts from the Shortcuts app, which reaches things like the Home app, reminders and messages.

1. Create the shortcut in the Shortcuts app.
2. Ask Muse to run it by its exact name.
3. The first time, the gadget asks you to allow that name. Tap **Allow** or **Don’t Allow**; parallel requests wait in a queue without a short timeout.

The screen switches to Shortcuts and comes back when it finishes. If the shortcut gives back text, Muse receives it. iOS does not let apps see your list of shortcuts, so Muse knows only the names it was told or that you have already allowed.

During a live call, Pal Again keeps its audio session active while iOS briefly switches to Shortcuts. The call may remain audible, but the Shortcuts screen can still cover Pal Again for a moment.

### Devices on your network

Muse can find devices on your Wi-Fi and send them web requests. The [skills in the Muse Gadget SDK](https://github.com/facebookincubator/muse-gadget-sdk/tree/main/skills) describe how to use many smart home devices.

- The first request to each device asks you on screen, showing its address.
- Only addresses on your own network work, never the Internet.
- Only HTTP and HTTPS work. Devices that need WebSocket, MQTT, UDP or SSDP are not supported yet.

### Apple Home (test feature)

> **OS requirement:** Apple discontinued the legacy HomeKit architecture on February 10, 2026. Accessing Apple Home requires **iOS 16.2 / iPadOS 16.2 or later**. Devices on iOS 15 (such as iPhone 6s running iOS 15.8.8) are no longer supported by Apple Home, so the **Home (Apple Home)** row automatically appears disabled and marked **Unavailable**.

On supported devices in the test build, open Settings → Apple Home (or the **Home (Apple Home)** row under **Permissions**) and tap **Connect Apple Home**. iOS presents its own system prompt. Once connected, **Muse controls home** is enabled and Muse gets full access to your home: rooms, accessories with their values, scenes, and automations. Locks, garage doors, and security systems still ask for on-screen confirmation. A command succeeds only when HomeKit applies the write without error and returns the current state when readable; the menu shows a compact summary rather than a full device catalog. Disconnect access in the Apple Home panel, and change the system permission in iOS Settings.

## Settings

The gear button opens **Settings**: under the avatar on an iPad, and in the header on an iPhone. It has:

| Setting | What it does |
|---|---|
| **Permissions** | Shows what iOS has allowed, with a link to system settings |
| **Apple Home** (test build) | Connects system Apple Home access and lets Muse control devices, scenes, and automations; also listed under **Permissions** |
| **Approved for Muse** | Lists shortcuts and network devices you allowed. Tap **Remove** to withdraw one |
| **Muse name and avatar** | Asks Muse to update them. They normally arrive by themselves, see [Muse's avatar and name](#muses-avatar-and-name) |
| **This device** | Battery and free space |
| **Screen brightness**, **Speech volume** | Screen brightness and how loud Muse speaks |
| **Voice recording** | Tap or hold for voice notes, and **Confirm before sending** to add a send button instead of sending as soon as you finish |
| **Chat history over Wi-Fi** | Direct sync between gadgets. Off by default, and still being tested |
| **Chat history in iCloud** | Sync through iCloud. On by default |
| **Keep Screen Awake** | Keeps the screen on while paired |
| **Help and Guide** | Explains pairing, chats, attachments, voice recording and permissions inside the app |
| **Diagnostics** | Technical log, including the result of each command |
| **Live Voice Calls with Muse (Beta)** | Enables audio-only calls with Muse. Works **independently** of video calls: turning it off keeps avatar video calls working if enabled below. Voice notes keep working as before |
| **Start a call when you say Hey Muse** | Hey Muse listens only on the main screen and never changes the microphone setting. Muting the microphone pauses detection without changing your Hey Muse preference. No audio is sent before detection. |
| **Video Calls with Muse's Avatar (Beta)** | Video call through Meta's media server (~1 Mbit/s): Muse shows its face and its lips move as it speaks. Works **independently** of voice calls |
| **Full duplex — interrupt by voice (Beta)** | Keeps the microphone open while Muse speaks so you can interrupt by voice without tapping a button. Works best with headphones; enables system echo cancellation on the speaker |
| **Call silence timeout** | How long a call waits in silence before ending automatically (30 sec to 1 hour, 45 sec by default) |
| **Muse Greets First** | Muse says hello at the start of a conversation, with or without video, so you hear that you are connected |
| **Tell Muse when a timer ends** | When a card timer finishes, the gadget plays a chime and sends Muse a chat message so the assistant can respond |
| **Short Replies to Voice** | Muse answers voice notes briefly, in plain sentences. Turn it off for full replies |
| **Share Testing Statistics** | Optionally sends anonymous app-flow events, features used, results, errors, device and app versions, plus Apple MetricKit reports. It never sends chat text or call transcripts, tokens, names, files, photos or audio |
| **Clear Chat History** | Deletes the saved chat |
| **Replace SDK Token** | Stores a different token |
| **Remove Muse Pairing** | Removes the pairing and keeps the SDK token. Afterwards remove this device in the Muse app too, under Settings > Devices, or it cannot be paired again |
| **Run Guided Setup Again** | Opens the five setup steps. **Back** at the top returns to the chat while the pairing is saved |
| **Reset App** (2.0) | Returns the gadget to its first-launch state, see [Reset the gadget](#reset-the-gadget) |

### Reset the gadget

**Reset App** at the bottom of Settings removes everything Pal Again keeps on this device: the SDK token, the pairing, the chat, the avatar, files, shortcuts and network devices you allowed, every setting and the gadget's own name. The app then opens the first setup step, as after a first install, and the gadget gets a new `MuseGadgetXXXXXX` name.

- **iOS permissions stay.** An app cannot withdraw them. Change them in iOS Settings > Pal Again.
- **Other gadgets keep their chat history.** The reset does not clear it through sync.
- **Remove the device in Muse too.** On your main phone open Muse, go to Settings > Devices and remove this gadget. Then pair it again from step 5.

Use the smaller buttons when you need less: **Clear Chat History** for the chat only, **Replace SDK Token** for the token only, and **Remove Muse Pairing** to pair again with the same token.

## Chat history

The app keeps your latest 200 messages on the device, including small photo previews, so they are still there when you reopen it.

**iCloud sync** copies the text to your other devices on the same Apple ID, usually within a few minutes. Photos stay on the device that took them, and others show **Photo from another device**. Devices on different Apple IDs do not sync.

Clearing the history with sync on also clears it on your other synced devices. Your conversation in Muse itself stays either way. On reconnect, Pal Again imports recent events that Muse exposes to the gadget credential. This is not a complete account chat list, so a side chat created in the main Muse app may still need **Connect Chat** once.

## Privacy

- **Your token and pairing data** stay in the iOS Keychain on the device.
- **Your messages, photos and voice notes** go to Muse, encrypted in transit, when you send them.
- **A live conversation** sends your voice to Muse only while its window is open. With video on, encrypted audio and video go directly between the gadget and Meta's media server for Muse. See the [privacy policy](../PRIVACY.md).
- **Your chat text** goes to your own iCloud account if iCloud sync is on.
- **Saved history** is not included in device backups.
- **Bluetooth** is used only during pairing.
- **Remote commands** cannot start without the permission iOS already gave the app, and the app never shows a permission prompt because of a remote command.
- **Testing statistics and crash diagnostics** are off until you agree. The app asks once, after pairing. When enabled, anonymous usage events are sent periodically and kept for up to 90 days; MetricKit reports are kept for up to 30 days. Turning sharing off deletes the device's pending queue.

Pairing protects your credentials from people passively listening, but it cannot stop an active attacker in the middle. Pair on a network you trust and check the `MuseGadgetXXXXXX` name. See [SECURITY.md](../SECURITY.md).

## Troubleshooting

| What you see | What to try |
|---|---|
| Muse does not find the gadget | Keep the pairing screen open on the gadget, close to the main phone, with Bluetooth on. Check that Developer Mode is on in Muse |
| Muse lists only **Other** for Wi-Fi | Type the gadget's network name and password. See [Set up the gadget](#set-up-the-gadget) |
| Muse rejects the token during pairing | Create a new token on gadgets.muse.ai and use **Replace SDK Token** |
| A long token is hard to paste on a small screen | Use the USB method in [BUILDING.md](BUILDING.md#put-a-token-on-the-device-over-usb) |
| **Connected to Muse VM** does not appear | Check the gadget's Internet connection, then look in **Diagnostics**. The app keeps retrying, waiting up to a minute between attempts |
| The app says Muse revoked the pairing | Use **Remove Muse Pairing**, then set the gadget up again |
| Pairing again does not work after removing the pairing or a reset | Remove the old device in Muse under Settings > Devices, then start pairing again |
| The setup guide opened by accident | Tap **Back** at the top (2.0). It is shown while a pairing is saved |
| There is no phone button beside the microphone | Turn on **Live Voice Calls with Muse (Beta)** and wait for the connection to Muse |
| "Muse missed that, please say it again" in a conversation | Repeat the sentence. Muse did not take that one |
| A video call shows no picture or stutters | It needs about 1 Mbit/s. Turn off **Video Calls with Muse's Avatar (Beta)** to talk by voice only |
| "No microphone access" when starting a conversation | Allow the microphone under **Permissions** |
| A command fails with `foreground_required` | Open the app on the gadget and keep it on screen |
| A command fails with `permission_required` | Allow that permission under **Permissions** |
| Vibration does nothing | Check Settings > Accessibility > Touch > Vibration on the device. iPads have no motor |
| History does not sync | Both devices need the same Apple ID, with **Chat history in iCloud** on. Open the app again to prompt a check |
| **Home (Apple Home)** is disabled (**Unavailable**) | Requires iOS 16.2 / iPadOS 16.2 or later; Apple discontinued the legacy HomeKit architecture on iOS 15 (e.g. iPhone 6s) |
| Need developer support | Email [support@exrector.com](mailto:support@exrector.com) or tap **Send a Report** at the bottom of Settings |

### Connecting Apple Health

In Pal Again settings, tap Connect next to Health. On iPhone and iPad running iPadOS 17 or later, the system asks which categories the app may read and write. A progress indicator appears while authorization is pending; any error returned by iOS appears beneath the button. After deleting and reinstalling the app, connect Apple Health again with this button. Empty results do not mean access was denied: iOS does not reveal per-category read authorization to apps.

## DockKit stand (super mega pre-alpha)

On iPhone with iOS 17 or later, mount the phone on a compatible stand. In **Settings → Enable DockKit**, the switch is gray only until Pal Again first detects a mounted stand. It stays available after disconnection and app restarts. You can change the setting before reconnecting. Leave room for movement. An attached stand can pause tracking using its hardware button. Tracking uses the front camera while the app is active and does not require a call.

On iOS 18 or later, ask Muse to check the stand status or find a person. Search is local. Asking Muse to look and take a photo with `dock.inspect` sends a JPEG. Detailed telemetry has a separate switch. See [tested stands and limitations](DOCKKIT-GUIDE.md).
