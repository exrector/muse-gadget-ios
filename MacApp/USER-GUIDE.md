# Pal Mac Again (Pre-Alpha) — User Guide (macOS)

> **What can I ask Muse to do?** See the [voice and text command guide](../Docs/VOICE-COMMANDS.md), including Mac and Direct Edition commands.

> [!WARNING]
> **Pre-Alpha release:** Pal Mac Again is currently in a very early **Pre-Alpha** stage. It is still a raw build under active development—expect bugs, unfinished details, and breaking changes between TestFlight updates.

<p align="center">
  <img src="../Docs/images/macos-pal-again.png" width="760" alt="Pal Again for macOS (Pre-Alpha)">
</p>

**Pal Mac Again** is a minimalist, floating circular Muse gadget for macOS. It stays quietly above your windows with zero clutter—focused purely on your live Muse avatar, hands-free voice/video calls, **"Hey Muse"** voice activation, and instant Drag & Drop file exchange.

Available in **5 languages**: English, Русский, Español, 简体中文, and 日本語 (follows your macOS system language automatically).

---

## 1. System Requirements & Editions

- **macOS 12.0 (Monterey)** or later (optimized for **macOS 26** with native Liquid Glass).
- **Apple Silicon (M1 / M2 / M3 / M4)** or **Intel Mac**.
- An active **Muse** account and an SDK token (`mgst_...`) from `gadgets.muse.ai`.

**Two editions are built from the same source code:**
1. **TestFlight / Mac App Store Edition (App Sandbox):** full floating companion with 18 skins, compact floating chat, calls, **"Hey Muse"**, `camera.capture`, `screen.capture`, `call.status` & `device.health`, `app.list`/`app.open`, `timer.set`/`list`/`cancel`, `audio.devices`, `display.info`, `downloads.list`, user-selected folder access (`fs.roots/list/read/write/mkdir/move/delete/search` via Settings → *+ Add folder…*), Apple Shortcuts (`shortcuts://`), Calendar, Reminders, Contacts, and Notifications.
2. **Direct / Power Edition (build from source, no App Sandbox):** includes everything above **plus** **Computer Use Engine** (`computer.status`, `move`, `click`, `drag`, `scroll`, `type`, `key`, `inspect`, `action` via Accessibility + CoreGraphics, opt-in toggle in Settings), **`system.run`** (terminal `/bin/zsh` execution with approval prompt), **`applescript.run`** (`osascript` with approval), `app.quit`, `window.list`, CLI `shortcuts.list` / `shortcuts.run`, `audio.volume`, and `media.control`.
   - See the [macOS build instructions](README.md) to build locally using your own signing identity.

| Feature | Apple Silicon (macOS 14+) | Intel Mac (macOS 14+) | macOS 12–13 |
|---|---|---|---|
| Floating gadget, all 18 skins, calls, file transfer, **"Hey Muse"** | Full support | Full support | Full support |
| Transparent avatar background (idle) — *Hard Alpha* | Optional (off by default) | Optional (off by default) | Disabled |
| Transparent avatar background (in calls) — *Hard Alpha* | Optional (off by default) | Disabled | Disabled |

---

## 2. First-Time Setup

Right-click the floating orb (or click the **Settings** gear button) and choose **Settings & Bluetooth…**.

### Step 1 — Enter Your SDK Token
1. Copy your SDK token (`mgst_...`) from `gadgets.muse.ai`.
2. Click **Paste** and then **Save**. The token is stored securely in your macOS Keychain.
3. Once your Mac is paired, the token field locks automatically. To change the token later, click **Forget pairing** first.

### Step 2 — Pair via Bluetooth
1. Check the **Wi-Fi network name (SSID)** field. If your Mac is on Ethernet or a hidden network, leave it as **`Current Wi-Fi`**.
2. Click **Open pairing window (MG-mac)**.
3. Open the official **Muse** app on your phone, add a new gadget, and select **`MG-mac`**.
4. Once pairing finishes, the status ring around the avatar turns **green** and your Muse avatar syncs automatically.

### Step 3 — Grant macOS System Permissions
In section **3. macOS System Permissions**, click **Allow** next to each item (or **Open Settings** to toggle it directly in macOS System Settings):
- **Microphone** — required for voice/video calls and **"Hey Muse"**.
- **Camera** — optional, for video feed during calls.
- **Bluetooth** — required for pairing your Mac as a Muse gadget.
- **Downloads folder** — allows auto-saving files that Muse sends you.
- **Local Network** — enables local device communication.
- **Automation (Shortcuts)** — lets Muse run your Apple Shortcuts on this Mac.

---

## 3. Daily Controls & Gestures

### Launch at login
Pal Again runs once per user. On Monterey and when using KeepAlive, changes to the login agent take effect the next time you sign in. Enabling launch at login leaves the current session running. The first update from a locally signed build to a Developer ID build may prompt for permissions again.

### Moving & Minimizing
- **Move anywhere:** click and drag the orb anywhere on your desktop. Its position (and the Settings window position) is saved automatically.
- **Minimize to screen edge:** **single-click the avatar's face/nose** to fold the orb into a compact **Screen Marker** docked at the edge of your display.
  - Active calls **continue uninterrupted** while minimized.
  - Drag the Screen Marker along any of the 4 screen edges to place it where you like.
  - Click the Screen Marker to expand the orb back out.

### Quick Buttons
The layout depends on the skin. Right-click the avatar for additional controls.

| Icon | Control | Action |
|---|---|---|
| ⚙️ `gearshape` | **Settings** | Open Settings & Bluetooth window |
| 📞 `phone` | **Call** | Start or end a live voice/video call (turns **red** during a call) |
| 🎙️ `mic` | **Microphone** | Mute or unmute your microphone (turns **orange** when muted) |
| 🔊 `speaker.wave.2` | **Speaker** | Mute or unmute Muse's voice (turns **orange** when muted) |
| 〰️ `waveform` | **Hey Muse** | Toggle hands-free **"Hey Muse"** voice wake word (turns **green** when active) |
| ⌨️ Keyboard | **Chat** | Show or hide the chat window |
| CC | **Call captions** | Toggle floating captions for voice and video calls |

### Floating call captions
Click CC before or during a call. In **Settings → Call captions**, drag the font slider from 12 to 36 pt. The example and any live captions update immediately. The curved arrow restores 18 pt. Chat text has a separate size setting. Captions start off and the app remembers your choice. Your words appear in light blue with a microphone, and Muse’s reply appears in white with a waveform. The panel sits near the bottom of the avatar’s display, lets clicks pass through and disappears when there is no text. Video captions depend on the server delivering transcript events for this call.


### Online Status Ring
A thin colored ring sits right outside the circular avatar on every skin:
- **Green ring** — Online and connected to Muse.
- **Yellow ring** — Offline, reconnecting, or not paired yet.

### Right-Click Menu
Right-click anywhere on the orb for quick access to:
- Start/End call, Mute mic/speaker, Hide/Show video (audio-only mode).
- **Show in Downloads** (jumps straight to the latest file Muse sent you).
- **Skin (Appearance)** switcher.
- **Always on top** toggle and **Menu bar icon** visibility.
- **Settings & Bluetooth…**, **Hide**, and **Quit Pal Mac Again**.

---

## 4. Voice & Video Calls and "Hey Muse"

### Starting a Call
- Click the **Call** button on any skin, **or**
- Enable **Voice wake word "Hey Muse"** (via the `waveform` button on the skin or in Settings) and simply say **"Hey Muse"**.
  - Wake-word detection runs **100% locally on your Mac** using the official `hey_muse.pte` model—nothing is uploaded until the wake word triggers.
  - If the orb is minimized to the screen edge, saying **"Hey Muse"** automatically expands it and starts the call.
  - When the call ends (or when your Mac wakes from sleep), **"Hey Muse"** automatically resumes listening.

### Hey Muse sensitivity

Open **Settings → Calls (Audio / Video) → Hey Muse sensitivity**. The selector stays visible even when Hey Muse is off. Changing the setting does not enable listening.

- **Automatic** is the starting setting unless you saved a manual choice. It estimates background level and boosts quieter sounds above that level by up to four times. The detector uses its standard threshold. This only changes the local wake-word input. System microphone volume and call audio stay unchanged.
- **Low** reduces accidental activations.
- **Default** uses standard sensitivity without automatic gain.
- **High** can help when you have to repeat yourself. It can also trigger more accidental calls.

The app reads the sample rate from incoming buffers and converts them to 16 kHz mono for the model on both Intel and Apple silicon. There is no need to change the system sample rate.

### Call Settings
- **Video calls with avatar** — show live animated video during calls (disable for audio-only).
- **Allow barge-in (Full Duplex)** — interrupt Muse naturally while it is speaking.
- **Muse greets first** — let Muse open the conversation when a call connects.
- **Auto-end on silence** — automatically hang up after your chosen period of silence.

---

## 5. File Transfer & Folder Access

Pal Mac Again supports lossless two-way file exchange directly through the official Muse protocol—no manual compression or format conversion needed:

### Sending Files to Muse (Drag & Drop)
- **Simply drag and drop any file** (images, `.wav`, `.pdf`, `.zip`, code, documents, etc.) directly onto the circular avatar screen—even during an active voice/video call.
- **Files `≤ 2 MB`** are uploaded immediately **as-is with no conversion** via `/chat/stream`.
- **Files `> 2 MB`** (or any extension rejected by `/chat/stream`) automatically switch to lossless chunked transfer (`file.read_chunk` + SHA-256 verification), so large uncompressed files arrive on the Muse VM bit-for-bit intact.

### Receiving Files from Muse
- Just ask Muse (by voice or in chat) to send you a file. Pal Mac Again automatically downloads it via `display.draw_file` (up to **128 MB**) and saves it to your `~/Downloads` folder.
- Large downloads (`> 20 s`) automatically continue in the background without hitting Muse's 30-second tool timeout and post a confirmation message in chat once saved.
- Right-click the orb and choose **Show in Downloads: `<filename>`** to reveal the latest received file in Finder.

### Letting Muse Browse or Read Folders on Your Mac
- Inside macOS App Sandbox, Muse **cannot see your folders by default** for your privacy.
- Before asking Muse to inspect, list, read, or write files in a local folder (including checking what is inside `~/Downloads`), grant access once in **Settings → Folder access → `+ Add folder…`**.
- You can select one or multiple folders at once on any drive and in any language (macOS Security-Scoped Bookmarks persist across restarts and can be revoked anytime in Settings).

---

## 6. Appearance & 11 Switchable Skins

Switch skins anytime in **Settings → Appearance (skin)** or via **Right-Click → Skin (Appearance)**:

1. **Transparent Edition** — smoked glass bezel revealing precision internal PCB electronics.
2. **Liquid Glass** — segmented frosted glass ring built with native macOS 26 Liquid Glass.
3. **Apple Watch** — brushed titanium bezel with 60 engraved notches, top Digital Crown, and side pushers.
4. **Ceramic** — monolithic milky-white ceramic case with silver trim and recessed buttons.
5. **Eclipse** — seamless glossy Jet Black monolith with stealth hover-reveal buttons.
6. **Unibody · Silver** — matte anodized silver aluminum with diamond-cut chamfer and Touch ID-style buttons.
7. **Unibody · Space Black** — dark anodized Space Black aluminum finish.
8. **Unibody · Starlight** — warm champagne-silver Starlight aluminum finish.
9. **Petal** — organic curved glass petals that bloom outward on hover.
10. **Aperture** — iPhone Pro-inspired concentric camera lens rings with an expanding active diaphragm.
11. **Floating** — weightless Apple Vision Pro-style spatial glass orbs with no unifying case.

### Screen Marker
In **Settings → Screen marker**, pick how the minimized edge handle looks: **Paw**, **Logo**, **Spark**, or **Custom file** (any PNG/JPG/SVG image of your choice).

### Transparent Avatar Background (*Hard Alpha*)
Both **Transparent avatar background (idle)** and **Transparent avatar background (in calls)** are experimental **Hard Alpha** options (off by default). They use Apple Vision to cut out the avatar's background so your character floats directly over glass skins. Because cutout edges can look rough depending on the avatar, enable them at your own risk.

---

## 7. Troubleshooting & Logs

- **Connection shows yellow / Offline:** open Settings and click **Reconnect**, or check your internet connection. After waking from sleep, Pal Mac Again reconnects automatically within a few seconds.
- **Muse says a folder is not authorized or cannot open `Downloads`:** open **Settings → Folder access** and click **`+ Add folder…`** to grant Pal Again permission for that folder (including `~/Downloads` if you want Muse to list its contents).
- **Muse can't hear you or "Hey Muse" doesn't trigger:** open **Settings → 3. macOS System Permissions** and verify **Microphone** shows **Allowed** (green checkmark).
- **Sharing diagnostics:** in **Settings → 4. Diagnostics & Logs**, make sure **Record logs** is enabled, reproduce the issue, and click **Share logs** to send `pal-mac-again.log` via Mail, AirDrop, or Messages.
