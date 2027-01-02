# What you can ask Muse to do in Pal Again

[Русская версия](VOICE-COMMANDS.ru.md)

A **human-facing guide to voice and text requests**, not a catalog of the Meta Muse cloud assistant's capabilities. These are actions Pal Again or Pal Mac Again performs on your Apple device. They are not exact trigger phrases: speak naturally in a call or type in the gadget chat. Muse chooses the appropriate tool and its parameters. To initiate conversation by voice, use “Hey Muse” if enabled; that is a separate mechanism.

**Start here:** “What can you do?”, “Set a timer for five minutes”, “Take a picture in front of you”, “Check the phone's battery”, “Open Notes on my Mac”. If several devices are available, say which one to use.

Public source snapshot: January 2, 2027. This guide describes registered capabilities and requirements, not guaranteed availability in every installed version, device or Muse account. Not every action has been physically verified. Developer-only diagnostics and unfinished research are not ordinary user-facing requests.

- **iPhone/iPad** — iOS/iPadOS 15+, with newer OS, hardware and permissions required for specific functions.
- **Mac** — Pal Mac Again on macOS 12+; **Mac Direct** — non-sandboxed Direct Edition only, with relevant settings and permissions. The Mac App Store edition has additional restrictions.
- **DockKit** — optional experimental alpha. The setting becomes available after detecting a compatible stand and must be enabled by the user. iPhone tracking on iOS 17+; stand commands on iOS 18+; no iPad motor control. Allow physical clearance and observe stand limits and cable slack.
- The app and connection must be ready; most mobile commands require the app to be visible. Camera, microphone, Health, HomeKit, Contacts, network, screen recording and other protected capabilities use system permissions. Do not ask Muse to bypass these.
- Live calls depend on Muse account eligibility. If unavailable, send text requests instead. Local speech synthesis is not Muse's live voice.

Tool names in the final column are for troubleshooting; you do not need to pronounce them.

## Getting started and calls

| What to say | Where | What happens | Tool |
| --- | --- | --- | --- |
| What can you do on this phone? Find camera commands. | iPhone/iPad | Describes the gadget and finds available commands with examples. | `device.guide`, `device.commands` |
| Check the battery, temperature and connection. | iPhone/iPad + Mac | Returns the available health and connection information for this device; fields differ. | `device.health` |
| What sensors does this phone have? | iPhone/iPad | Lists hardware and OS capabilities, not live measurements. | `device.sensors` |
| What macOS version and app are active? | Mac | Returns Mac status and frontmost app. | `device.status` |
| Call me. Start a video call. | iPhone/iPad + Mac | Starts a call using current settings if the Muse account supports calls. | `call.start` |
| Are we connected? Is the microphone on? | iPhone/iPad + Mac | Checks call phase and microphone status. | `call.status` |
| Mute my microphone. Unmute it. | iPhone/iPad + Mac | Changes your microphone transmission during a call. | `call.mute`, `call.unmute` |
| Hang up. | iPhone/iPad + Mac | Ends the active call. | `call.hangup` |

## Display, avatar and sound

| What to say | Where | What happens | Tool |
| --- | --- | --- | --- |
| Show 'Do not disturb' on the screen. | iPhone/iPad + Mac | Shows a short caption. | `display.set_caption` |
| Show the name 'Pal'. | iPhone/iPad + Mac | Changes the locally displayed name, not the Muse account. | `display.set_name` |
| Set the screen brightness to half. | iPhone/iPad | Sets screen brightness while the app is visible. | `display.set_brightness` |
| Show a shopping list card. Remove it. | iPhone/iPad | Shows or removes an on-screen card. | `display.show_card`, `display.clear_card` |
| Set a five-minute timer. Show my task progress. | iPhone/iPad | Shows a countdown or progress card. The timer has a sound and notification. | `display.show_card` |
| Show the picture from your file. Clear it. | iPhone/iPad | Shows an image from Muse's workspace and clears it on request. | `display.draw_file`, `display.clear_image` |
| Save this file to my Downloads. | Mac | Transfers a file from Muse's workspace to the Mac. | `display.draw_file` |
| Add the 'joy' animation from this clip. Which animations are available? | iPhone/iPad | Caches a named silent MP4 and lists local reactions; does not replace the official avatar. | `display.set_avatar`, `display.list_animations` |
| Play joy. Stop that animation. | iPhone/iPad | Plays a saved reaction once over the avatar, including calls, or stops it. No motor movement on its own. | `display.play_avatar`, `display.stop_avatar` |
| Use this clip for idle. Restore the original idle animation. | iPhone/iPad | Locally overrides an idle/listening/thinking/speaking loop with a saved clip; official avatar, live video and voice are unchanged. | `display.set_state_animation`, `display.clear_state_animation` |
| Read this short text aloud outside a call. | iPhone/iPad + Mac | Speaks through the device's system synthesizer, not Muse's live voice. | `audio.speak` |
| Make local speech quieter. | iPhone/iPad | Sets local speech volume, not system call volume. | `voice.configure` |
| Record a short sound. | iPhone/iPad | Records a short sample (about two seconds) with microphone access. | `voice.record` |
| Turn the flashlight on. Turn it off. | iPhone/iPad | Controls the flashlight if present. | `torch.set` |
| Give me a vibration. Play a double haptic. | iPhone/iPad | Single vibration or supported pattern, depending on hardware and settings. | `haptics.impact`, `haptics.play` |
| Which microphones, speakers and displays are connected? | Mac | Lists available audio devices and displays. | `audio.devices`, `display.info` |
| Set Mac volume to 30%. Pause media. | Mac Direct | Changes system volume or sends a media control to the current player. | `audio.volume`, `media.control` |

## Camera, sensors and perception

| What to say | Where | What happens | Tool |
| --- | --- | --- | --- |
| Take a picture in front of you. | iPhone/iPad + Mac | Takes one frame and returns it to Muse; mobile defaults to the front camera, Mac to webcam. Delivery differs. | `camera.capture` |
| Take a photo with the rear camera. | iPhone/iPad | One frame from the explicitly selected rear camera; tracking camera is unchanged. | `camera.capture` |
| Look at my Mac screen. | Mac | Captures the screen with Screen Recording permission and sends it to chat. | `screen.capture` |
| Can you see a person or hand nearby? | iPhone/iPad | Reads available local observations when perception and sharing are enabled. No image or identity recognition. | `perception.status` |
| Where is this phone now? | iPhone/iPad | Returns location with permission. | `location.current` |
| How is the phone tilted? What's its orientation and magnetic field? | iPhone/iPad | Reads available acceleration, gyro, magnetic field, altitude and activity. | `motion.snapshot`, `motion.environment` |
| Sample the phone's motion for a second. | iPhone/iPad | Collects a brief bounded series of readings, not an indefinite stream. | `motion.sample` |
| Count my steps over the next five seconds. | iPhone/iPad | Short live step sample with Motion permission, not day history. | `motion.steps` |
| What's the air pressure? | iPhone/iPad | Returns pressure and relative altitude if a barometer is available. | `motion.barometer` |

## Daily life and home automation

| What to say | Where | What happens | Tool |
| --- | --- | --- | --- |
| What's on my calendar today? Add a meeting tomorrow at 3 PM. | iPhone/iPad + Mac | Reads or creates an Apple Calendar event with permission. | `calendar.list`, `calendar.create` |
| What tasks are incomplete? Remind me at 6 PM to take out the trash. | iPhone/iPad + Mac | Reads or creates Apple Reminders with permission. | `reminder.list`, `reminder.create`, `reminders.list`, `reminders.create` |
| Mark that reminder complete. Delete it. | iPhone/iPad | Completes or deletes the selected reminder. | `reminder.complete`, `reminder.delete` |
| List scheduled notifications. Notify me in an hour. Cancel it. | iPhone/iPad | Manages the app's local one-shot notifications. | `notification.list`, `notification.schedule`, `notification.cancel` |
| Show a notification: time for a break. | Mac | Displays a native macOS notification. | `notify.send` |
| Set a ten-minute timer. Which timers are running? Cancel it. | Mac | Creates, lists and cancels Mac countdown timers. | `timer.set`, `timer.list`, `timer.cancel` |
| Find Anna in my address book. | Mac | Searches Apple Contacts by name with permission. | `contacts.search` |
| Copy this phrase to the clipboard. | iPhone/iPad + Mac | Copies text into the system clipboard. | `clipboard.set` |
| What's currently on my clipboard? | Mac | Reads Mac clipboard text on explicit request; no equivalent remote read on iOS. | `clipboard.get` |
| Run my 'Good Morning' shortcut. | iPhone/iPad + Mac | Runs an existing Apple Shortcut by name with required permissions; new names require on-device approval on iOS. | `shortcuts.run` |
| Which shortcuts are available? | iPhone/iPad + Mac Direct | On mobile, previously approved shortcuts; on Mac Direct Edition, available local shortcuts. | `shortcuts.list` |
| What smart home devices are there? Is the kitchen light on? | iPhone/iPad | Reads Apple Home when supported, enabled and authorized. | `home.inventory`, `home.read` |
| Turn on the kitchen light. Run the Evening scene. | iPhone/iPad | Changes a supported accessory setting or runs an existing scene. | `home.control`, `home.scene` |
| Which Home automations are available? Enable the evening one. | iPhone/iPad | Lists, runs or toggles an existing automation; does not create arbitrary new rules. | `home.automation` |
| What services are on my local network? | iPhone/iPad | Discovers advertised Bonjour services, not every IP address. | `lan.discover` |
| Request status from my authorized home server. | iPhone/iPad | One authorized HTTP(S) request to a local address; new host and port need approval. | `lan.request` |

## Apple Health: user-authorized data

| What to say | Where | What happens | Tool |
| --- | --- | --- | --- |
| Show my health summary for the week. How many steps did I take today? | iPhone/iPad | Reads authorized Apple Health data including activity; not medical advice and records may be unavailable. | `health.summary`, `health.activity` |
| How did I sleep? What was my heart rate yesterday? | iPhone/iPad | Reads recorded measurements, not a real-time heart-rate measurement. | `health.sleep`, `health.heart_rate` |
| Show my weight history and available vital signs. | iPhone/iPad | Reads authorized body measurements and vital signs. | `health.body`, `health.vitals` |
| Show my workouts and available health profile data. | iPhone/iPad | Reads authorized HealthKit records. | `health.workouts`, `health.profile` |
| Log my weight of 72 kg and blood pressure of 120 over 80. | iPhone/iPad | Writes only the supported values you provide, with write permission. | `health.log`, `health.log_blood_pressure` |
| Log a 30-minute walk. Record sleep from 11 PM to 7 AM. | iPhone/iPad | Logs the workout and sleep periods you specify. | `health.log_workout`, `health.log_sleep` |
| Delete the measurement you added by mistake. | iPhone/iPad | Deletes only matching records created by Pal Again. | `health.delete` |

## DockKit stand — optional alpha

| What to say | Where | What happens | Tool |
| --- | --- | --- | --- |
| Look left. Tilt up a little. Hold still. Follow me. | iPhone · DockKit | Turns or applies the requested tracking mode. Does not automatically take a photo. | `dock.look` |
| Find me. Look at the person on the left. Follow the speaker. | iPhone · DockKit | Local search and subject selection if supported; no identity recognition. | `dock.find`, `dock.focus` |
| Where are you looking? What movements can you do? | iPhone · DockKit | Reads status and available capabilities, which vary by model. | `dock.status`, `dock.capabilities` |
| Wait briefly for someone to appear. Show tracking observations. | iPhone · DockKit | Briefly waits for a change or reads authorized telemetry, not continuous monitoring. | `dock.watch`, `dock.telemetry` |
| Look right, take one picture and return. | iPhone · DockKit | Turns, captures one front-camera frame on explicit request and restores pose. | `dock.inspect` |
| Measure distance straight ahead of the screen. | iPhone · DockKit | Single center-depth reading using TrueDepth or explicitly requested rear LiDAR; not necessarily a specific person's distance. | `dock.distance` |
| Nod. Shake your head. Look surprised. | iPhone · DockKit | Performs a supported gesture; speed and amplitude depend on the stand. | `dock.gesture` |
| Remember the direction to the door. Look there. Forget it. | iPhone · DockKit | Saves, recalls or forgets a named direction for the session. | `dock.place` |
| Turn right and return. Make a full turn if the stand supports it. | iPhone · DockKit | Runs a supported multi-step or continuous move; never assumes unsupported angles. | `dock.sequence`, `dock.velocity_lab` |
| Save this gesture as Greeting. Which gestures are available? Repeat the saved gesture. | iPhone · DockKit | Manages motion programs and validated recipes; particular gestures depend on build and stand. | `dock.library`, `dock.recipe` |
| Rotate the phone to landscape. Return to portrait. Recenter the stand. | iPhone · compatible stand | Only when the compatible stand and function are available; not universal DockKit support. | `dock.orientation`, `dock.recenter` |
| Create a Greeting behavior from supported actions. Which behaviors are saved? Run Greeting. | iPhone/iPad | Creates or edits the behavior catalog and runs a saved behavior once. Motion requires a compatible stand. Event metadata alone does not trigger execution. | `behavior.catalog`, `behavior.run` |

## Mac: files, apps and computer control

| What to say | Where | What happens | Tool |
| --- | --- | --- | --- |
| Open Safari. Which apps are running? | Mac | Opens an app and lists running Mac apps. | `app.open`, `app.list` |
| Open this website in the browser. | Mac | Opens the specified HTTP(S) address in the default browser. | `url.open` |
| What's in Downloads? Which folders have I authorized? | Mac | Lists downloads and authorized folders. | `downloads.list`, `fs.roots` |
| List files in the authorized folder. Find the report by name. | Mac | Lists and searches by name inside an authorized folder. | `fs.list`, `fs.search` |
| Read this text file. Save this note in a new file. | Mac | Reads and writes text files within the authorized scope. | `fs.read`, `fs.write` |
| Create a Reports folder. Move this file there. Move the unwanted file to Trash. | Mac | Creates, moves, renames and trashes files inside authorized folders. | `fs.mkdir`, `fs.move`, `fs.delete` |
| Read the large file I dropped onto the avatar. | Mac | Uses a user-staged file when available in the transfer list. | `file.list_transfers`, `file.read_chunk` |
| Quit Notes. Which windows are open? | Mac Direct | Quits the selected app and lists visible windows. | `app.quit`, `window.list` |
| Check whether computer control is ready. What's in the active window? | Mac Direct | Checks permissions and available UI elements. | `computer.status`, `computer.inspect` |
| Click this button. Move the cursor. Drag the item. Scroll down. | Mac Direct | Operates the UI only with Computer Use enabled and permissions granted. | `computer.click`, `computer.move`, `computer.drag`, `computer.scroll`, `computer.action` |
| Type this text. Press Enter. | Mac Direct | Types into the focused field or presses a key. Consequential actions require appropriate consent. | `computer.type`, `computer.key` |
| Run this shell or AppleScript task. | Mac Direct | Direct Edition only, subject to system restrictions and approval. Not available on mobile or Mac App Store edition. | `system.run`, `applescript.run` |


## What is not a Muse voice command

- **Full Duplex**, captions, appearance, chat selection and sensor access are app UI settings. Do not assume every switch can be changed by voice.
- **Share** (iOS/iPadOS) and file drag-and-drop (Mac) are initiated by the user in the system sheet or app; confirm the destination chat before sending. They do not grant unrestricted access to phone photos, files or clipboard.
- Apple Health depends on supported hardware, service, permissions and recorded data. It does not promise a live Apple Watch feed, diagnoses or continuous capture.
- Siri and Apple Shortcuts can invoke separate App Intents on supported OS versions. They are not the same as a request to Muse.
- If an action fails, specify the device and ask for the actual result. Acceptance does not equal completed motion, playback or file delivery. Never retry a failed physical movement blindly.

## Maintaining this guide

Use the connected build's registered commands as the source of truth: [iOS registry](../App/Sources/Commands/IOSCommandRegistry.swift), [HomeKit](../App/Sources/Commands/MuseHomeKit.swift), [HealthKit](../App/Sources/Commands/MuseHealthKit.swift), [Mac registry](../MacApp/Sources/PalMacAgainApp.swift). iOS also provides a live Muse command search in Settings, reflecting the current build. Update both language versions when user-facing capabilities change and note the platform conditions. Internal diagnostics and infrastructure commands are intentionally excluded or abstracted to user intent.

See also: [technical reference](COMMANDS.md), [iOS/iPadOS user guide](USER-GUIDE.md), [DockKit guide](DOCKKIT-GUIDE.md), [Mac user guide](../MacApp/USER-GUIDE.md).
