# DockKit and Muse context · December 2026 test log

[Русская версия](DOCKKIT-TESTS.ru.md) · [Current setup and commands](DOCKKIT-GUIDE.md)

This is a chronological test record. Early entries describe older builds, not current behavior. In particular, the original manual search and its 18-second timer were replaced, and current DockKit activation is independent of Hey Muse.

## What Muse can observe

The stand reports motor angles: yaw is pan, and pitch is tilt. In the tested stand's coordinate system, positive yaw is to the right when facing the iPhone and negative pitch is upward. Use `yaw_normalized_deg` when crossing the wraparound point. `sample_age_s` gives the age of the reading; values older than two seconds are not reported as current. These are motor angles, not the phone's position in a room. A magnetic mount can distort compass heading.

The call video shows the other party, not a room view available to the model. The app separately collects face counts, exposure estimates, and selected DockKit subjects when available. Describing objects requires an explicit image request: each photo has its own `camera.capture` or `dock.inspect` call. Search and depth measurement do not send photos.

## Connection and automation limits

In the initial implementation, the Hey Muse toggle also controlled the stand's behavior while the app was active. Turning it off stopped face observation, motor control, reactions, and search without revoking separately permitted phone features. The call microphone had independent state: muting it stopped wake-phrase detection without changing the Hey Muse setting. The app could play a configured local greeting when someone returned. Seeing a face did not automatically place a call, stream speech, or take a picture. For the current switches, see the [setup guide](DOCKKIT-GUIDE.md).

The command catalog is advertised through `link.register` and `commands_v2`. Muse sends `link.invoke`, and Pal Again replies with `link.result`. The versions of `MuseRuntime.swift` and `Vendor/muse-gadget-sdk/linux/src/musegadget/link_client.py` examined for this work had no documented model input for an arbitrary continuous telemetry stream. The app did not inject custom packets, impersonate user messages, or replace the audio stream.

- `dock.status` and `call.status` are snapshots on request. DockKit actions also return state. With following enabled, that state does not mean the stand will stay in the reported pose.
- To watch changes, read `scene.cursor` from `dock.status` and pass it as `cursor` to `dock.watch`. Process the new event indices and advance the cursor. One watcher can wait for up to 12 seconds at a time; after each reply, Muse needs another request. The in-memory history holds the last 12 changes and the cursor is session-scoped. Read a fresh snapshot after a gap. Motor angles are sampled from current state; individual changes do not wake the model.
- A continuous local sensor feed does not imply a continuous Muse subscription. Automatic model wake-up on every event was not verified.
- One face in view does not mean only one person is in the room. Speaking and gaze confidence come from Apple when supported. Tracking IDs are not sent or associated with names. Focusing on a speaker requires confidence of at least 0.65. It is a target selection request, not identity verification or continuous speaker switching.
- In the initial implementation, saved directions lasted until disconnect, backgrounding, or switching Hey Muse off. Up to 16 labels were kept in memory, not a room map. Re-record directions after moving the stand.

## Original search and scene estimation

A face-count change had to remain stable: about 0.8 seconds for arrival and 3 seconds for absence. Stopping the camera made the state unknown. Turning the feature off, holding position, switching cameras, or losing the feed should not look like someone leaving. Exposure was estimated as EV100 from the aperture, shutter duration, and ISO: below 3 was dim, 3 to below 8 was moderate, and 8 or higher was bright. This heuristic stabilized for 1.5 seconds and measured neither lux nor screen brightness.

After losing a previously stable face, the app logged `lost`. Returning from hold to follow allowed ordinary tracking to reacquire the face first. If it did not, search used the last known pose for up to three minutes. Auto-search was limited to one start per minute. The original manual search checked the current frame, the last known direction, and a ±36° sector around that direction, with increments of up to 18° horizontally and 8° vertically. Without a hint it used the starting pose. This was a limited scan, not a full turn or identity check.

The original path allowed 10 steps and an 18-second timer that requested cancellation of the current move. Physical stopping depended on firmware. Two consecutive face observations yielded `found`. Hold stopped the search and held the pose. `not_found` or `search_timeout` prevented endless motion. In waiting mode, the camera continued observing locally. A hardware or camera failure switched to hold.

## Sensors and system features

| Source | Implementation and limits |
| --- | --- |
| Core Motion | `motion.snapshot`, `motion.sample`, `motion.environment`, `motion.steps`, and `motion.barometer`. Gravity, orientation, acceleration, gyroscope, magnetic field, movement, pressure, elevation, steps, floors, and pace are conditional on availability. Missing does not mean zero. |
| Cameras | Reports camera types, depth support, field of view, and flash. The seven configurations reported included virtual multi-camera devices. |
| TrueDepth and LiDAR | `dock.distance` with an active stand. Median absolute depth over an 11×11 central patch, with at least 60 valid samples. Measures a central surface, not a recognized object. The tracking session temporarily releases the camera for this measurement. |
| AVFoundation and DockKit | Face count, exposure estimate, gaze and speaking confidence when available, tracking and button state, and angles. System tracking is disabled while the app controls the motors itself. |
| Core Location | Coordinates, accuracy, speed, course, floor, and altitude when available, explicitly requested, and authorized. Coordinates were not requested in this test. |
| iOS | Power, thermal state, storage, Low Power Mode, Reduce Motion, maximum refresh rate, anonymized audio routes, volume, input availability, and orientation. The proximity state is read only if monitoring is already enabled, to avoid blanking the display. |
| Separate services | Apple Home, Health, notifications, calendars, reminders, Shortcuts, and other entries in the command reference use their respective permissions. |
| Out of scope | No raw SensorKit light readings, Face ID biometrics, arbitrary internal iOS sensors, UWB session with external peers, ARKit room map, Apple Watch measurements, or continuous ambient audio analysis. An entry in the sensor inventory does not mean the app is currently sampling it. |

## December 18 · iPhone 15 Pro Max

Times described in the test record are Moscow time; device logs use UTC. The report omits call content, coordinates, and images.

| Stage | Check and result |
| --- | --- |
| 1 | On an earlier build during a live call, a rightward command moved yaw from 1.393 to 1.659 radians and returned to follow. The call log showed audio transmission during the movement. The new commands were not all tested inside a call. |
| 2 | A test build registered 72 commands. The phone returned seven camera configurations, one face, one DockKit object, `indoor`, `motion.snapshot`, and `motion.barometer`. Search found the target without moving. Both `dock.distance` calls returned `center_m` and valid JSON; accuracy was not checked with a tape measure. |
| 3 | Added a call-state check before further app restarts. |
| 4 | Face count dropped from one to zero. Auto-search was already using the motors, and a concurrent command returned `dock_busy`. Three steps later, it found a face and the count returned to one. |
| 5 | A temporary direction was saved and the nod command accepted. Four rightward moves changed yaw from 4.384 to 5.449 radians, about 61°. `dock.watch` returned a change. Seven seconds later, search found a face in two steps and restored follow. The temporary direction was deleted. |
| Final build | Added `motion.environment`, updated copy, and removed the automated test scenario. On-device actions used the same command registry as Muse; the in-call check was issued directly through Muse. |

Hardware tests were not complete for multiple people, active speaker selection, low light against a reference light source, returning to a saved direction after moving the stand, reaching beyond the search limit, denied permissions, or sustained heating. New gestures other than the nod and `look_up` were not visually calibrated. If there is no matching avatar clip, the stand can still perform the physical movement.

At code commit `9abf4c7`, the iPhone recognized the stand after restart, resumed following, and consistently saw one face. Muse acknowledged registration at 03:01:55. No call was active before the final installation.

Xcode passed 240 tests, including command examples, the size of `device.guide`, Russian direction parsing, debouncing and freshness rules, event history, and search step limits. Intermediate runs passed 234 and 240 tests. `Tools/run-protocol-smoke.sh` passed pairing v5, BLE framing, the extension core, and 17 public response cases. The first catalog build exposed that LiDAR requires iOS 15.4, so a version guard was added. Automated turn and measurement scenarios were removed from the final app.

## Fast manual search: horizon and a 120° sector

The new `dock.find` path replaced the manual stepped search. Automatic search after a lost face retained the earlier bounded algorithm.

- The iPhone uses gravity to check that the front camera points along the horizon, independently of portrait or landscape. Small calibration moves level it if necessary. Mechanical yaw zero means straight ahead relative to the stand, not the direction it was facing when the command arrived.
- The app first checks the center frame, then can pan to +60° and from there to −60°. The 120° figure is the width of the sector, not total motor travel. Stand limits can narrow it. DockKit speed limits and fresh camera frames constrain the scan. The initial fast implementation stopped on timeout, missing frames, leaving the horizon tolerance, or a Hold request; later builds changed how horizon drift is handled.
- Vision looks for a face or upper body in fresh frames and confirms a detection twice. No search frames or bounding boxes are sent, and no separate Insta360 session is used. Detection cancels the motion; after verifying that the stand stopped, DockKit attempts to center the subject. Detection alone does not prove centering.

| Flow 2 Pro test | Observed outcome |
| --- | --- |
| Initial tests | With the physical tracking switch off, the accessory stayed connected but returned `dock_unavailable`. With it on, camera frames arrived but not fresh angles, so neither run moved the stand. Resuming from hardware pause now starts a new motor-angle subscription; stale data triggers one retry. If readings remain unavailable, search returns `motor_position_unavailable` without moving. IMU tilt is not a substitute for motor readings. |
| Build 61 | Fresh frames and angles arrived and the first pass started, then stopped with `horizon_out_of_range`. The 120° sector was planned, not completed. The stationary IMU estimate was about 9–10° off level. The cause was not isolated. |
| Build 62 | With drift over 6°, only the current movement was interrupted. After stopping, the app corrected tilt and resumed local search toward the same boundary, using the measured tilt-axis response if known. Up to four corrections were allowed within the old overall timeout; stale IMU data, failure to level, and a physical stop were not ignored. Both runs began the second leg after one correction on the first and returned `search_timeout` without confirming detection or the opposite edge. One face appeared in normal detection after search ended. Angles and camera frames remained fresh. `sector_deg=120` was the planned width; `legs=2` meant the second movement had begun, not finished. The 18-second budget included preparation, leveling, and motion. |
| Build 63 | Removed the shared 18-second timer from manual search. After initial leveling, tilt stays fixed while the stand pans to +60° and then back to −60°. Vision runs during both legs. Small tilt changes do not interrupt the sweep; readings are logged at the edges. Each finite DockKit move has a completion check, and the transport command retains an outer failsafe. Stale angles or frames, manual stop, and disconnect can still interrupt a move. The log distinguishes started legs from reached edges. The physical run returned `sector_unavailable` with zero legs and zero planned degrees before moving: the yaw correction used a reading taken before leveling the tilt. |
| Build 64 | Levels tilt first, then reads fresh yaw and rechecks both axes after moving. One further correction is allowed if the error decreases. The sector is relative to mechanical zero, not the residual yaw. `sweep origin` logs the measured angles; a zero it cannot confirm returns `forward_zero_unconfirmed`. |

**Build 64 hardware result:** After restarting the motor-angle feed, the correction to mechanical zero was about +4.64°. The next measurement confirmed yaw +0.17° and optical tilt −0.24°. Both edges were reached (+60.33° and −60.10°), and Vision found a person about 9 seconds after the first pan command. Normal following resumed. The result was `centered=false`: centering was not verified. Optical elevation at the edges was about +9.19° and +6.94°, so the camera was level at the starting position, not throughout the sweep. The cause was not isolated. Belkin was not tested in this run.

## December 20 · DockKit switch

1. **Availability gate:** 307/307 Debug simulator tests passed. `testDockActivationRequiresLiveDetectionAndForeground` covered 16 combinations of foreground state, saved setting, and passive and active observation state. `plutil` checked five `Localizable.strings` files, and an unsigned generic iOS Release build succeeded. The logic test did not simulate Apple accessory events or verify appearance. Protocol smoke tests also passed pairing v5, BLE framing, the extension core, 17 response scenarios, and eight Meta caption segmentation cases. The original pass verified 75 local links across seven documents.
2. **Keep the switch available after first detection:** Replaced the old requirement to lock it on disconnect. Two tests covered the initial lock despite a previously enabled flag, persistence after discovery, reloading `UserDefaults`, changing the choice without a stand, recovery from a logged hardware-button event, and persistence after clearing the test log. Debug simulator: 308/308; unsigned generic iOS Release build succeeded. A physical test still needed to check detection with Settings closed and persistence after restart with no stand attached.
3. **Unlock on the first DockKit event:** Removed the log-based recovery path. Apple's `docked` state now unlocks the switch when the app opens on the stand or a stand is connected while the app is open. Tracking can remain paused. The app persists one local flag. Debug simulator: 308/308, including persistence and no automatic tracking activation. Neither connection sequence was retested on a physical iPhone in this run.

## Apple references

- [Controlling a DockKit accessory using your camera app](https://developer.apple.com/documentation/dockkit/controlling-a-dockkit-accessory-using-your-camera-app)
- [TrackedPerson](https://developer.apple.com/documentation/dockkit/dockaccessory/trackedperson)
- [AVCaptureDepthDataOutput](https://developer.apple.com/documentation/avfoundation/avcapturedepthdataoutput)
- [Exposure duration](https://developer.apple.com/documentation/avfoundation/avcapturedevice/exposureduration) and [ISO](https://developer.apple.com/documentation/avfoundation/avcapturedevice/iso)
- [CMMotionManager](https://developer.apple.com/documentation/coremotion/cmmotionmanager) and [CMAltimeter](https://developer.apple.com/documentation/coremotion/cmaltimeter)
- [SensorKit reading requirements](https://developer.apple.com/documentation/sensorkit/configuring-your-project-for-sensor-reading)

See also the [initial measurements (Russian)](DOCKKIT.ru.md), [command reference (Russian)](COMMANDS.ru.md), and [avatar animation guidelines (Russian)](AVATAR-TRANSITIONS.ru.md).
