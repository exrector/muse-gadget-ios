# DockKit · SUPER MEGA PRE-ALPHA

[Русская версия](DOCKKIT-GUIDE.ru.md)

DockKit is an experimental Pal Again feature for iPhone. The stand can move the phone. Before enabling it, make sure the phone is secure and the mount and cable can move freely. Available axes, controls, events, angles, and behavior on disconnect vary by model.

## Setup

1. Pair a compatible stand with your iPhone as directed by the manufacturer and mount the phone. Open Pal Again → **Settings → Enable DockKit**. Classic and Modern share this setting.
2. The switch is gray only until Pal Again first detects a mounted accessory. Seeing the stand in the Bluetooth device list is not enough. When the app is in the foreground, it receives [Apple's accessory state changes](https://developer.apple.com/documentation/dockkit/dockaccessorymanager/accessorystatechanges), even with Settings closed. Detection does not need the camera, motors, or telemetry sharing.
3. Enable DockKit and allow camera access for tracking. If tracking is paused with the stand's physical button, the app still recognizes the stand. Enabling DockKit in the app does not override that pause.
4. To let Muse read detailed measurements, enable the separate dock telemetry setting. Turning telemetry off does not disable local following or basic status replies.
5. After the first detection, the switch stays available even when the stand is disconnected or the app restarts. Connecting the stand does not enable the setting automatically. If you left it enabled, app control resumes on reconnect. When Pal Again goes into the background, its controller stops; iOS system tracking is separate.

You can mount the phone with Pal Again already open or open the app while the phone is on the stand. The first DockKit connection event is enough, even if tracking is paused. Pal Again saves one local flag; it does not need diagnostic logs, the stand model, or the button state. Resetting all app data clears the flag.

The setting is available on iPhone with iOS 17 or later. Muse commands for DockKit are registered on iPhone with iOS 18 or later. A command appearing in the catalog does not mean the stand is connected. Check its status before moving it.

## Hardware tested

| Stand | Observed | Limits |
| --- | --- | --- |
| Belkin Auto-Tracking Stand Pro, MMA008dq05BK, firmware 2.10.8 | Physical pause and resume events, angle readings, about 14° of pan and 8.5° of tilt | Motorized portrait/landscape rotation through DockKit was not confirmed. Do not assume the Flow sweep results apply to Belkin. |
| Insta360 Flow 2 Pro, firmware 5.50.80 | Angle and speed readings, hardware pause, and experimental portrait/landscape rotation. In build 64, the stand reached +60.33° and −60.10° and found a person in about 9 seconds. | Centering was not confirmed in that run, and the camera tilted above the horizon at the sweep edges. Vendor-specific commands are Debug-only. |

The test phone was an iPhone 15 Pro Max. Firmware versions refer to the units tested. The new switch behavior still needs a hardware check on both models. See [test history](DOCKKIT-TESTS.md), [telemetry and measurements (Russian)](DOCKKIT-TELEMETRY.ru.md), and [model comparison (Russian)](DOCKKIT-CAPTURE-PLAN.ru.md).

## Muse commands

These are example phrases to use with Muse. Results depend on command availability, the active screen, permissions, hardware pause, and any operation already in progress.

| Command | Example | Result |
| --- | --- | --- |
| `dock.status` | “Which way are you looking?” | Reports the mode, available angle readings, and observations. No photo. |
| `dock.watch` | “Tell me if someone appears.” | Waits for one change for up to 12 seconds. Continued monitoring requires another request. |
| `dock.telemetry` | “Show me the latest readings.” | Returns a limited history with separate permission. No images or audio. |
| `dock.look` | “Look to the right,” “Hold still,” “Follow me.” | Pans the stand, holds its position, or resumes tracking. No photo. |
| `dock.sequence` | “Look both ways, return, nod and follow me.” | Executes up to 128 steps on iPhone in one call. No photos or system speech. |
| `dock.library` | “Remember that move.” | Store and inspect custom motion programs on iPhone without moving. |
| `dock.find` | “Find me,” “Look around.” | Searches locally for a face or upper body with the front camera across a sector of up to 120°. Does not identify people. Detecting and centering a person are separate outcomes. |
| `dock.focus` | “Follow the person speaking.” | Selects a target by position or by Apple's speaking signal when available. |
| `dock.gesture` | “Nod,” “Shake your head.” | Moves the stand. Avatar animations are triggered separately. |
| `dock.place` | “Remember this direction as the door.” | Saves the current angle under a name. Can look toward a saved angle, list names, or forget one. Labels are cleared on disconnect. |
| `dock.distance` | “Measure the distance straight ahead.” | Measures depth at the center using TrueDepth, or the rear LiDAR if explicitly requested. Interrupts normal capture and does not necessarily measure distance to a person. |
| `dock.inspect` | “Look left, take a picture, then return.” | On explicit request, sends one front-camera JPEG to Muse and attempts to restore the previous pose and tracking mode. |

For a single turn or a tuned yes/no gesture, use `degrees` (yaw 1–360°, pitch 1–90° within stand limits). Choose either `duration_s` (0.18–15 s) or `speed_deg_s` (at least 2). Actual speed depends on the stand. Save a direction with `dock.place` and use `go` with the same name to return. Interrupt with `dock.look` and `direction=hold`.

Send one `dock.sequence` to visit two offsets from the start, return, nod and resume tracking.

```json
{"steps":[{"yaw":40},{"from_start_yaw":-40},{"home":"start"},{"gesture":"yes"}],"finish":"follow","async":true}
```

Use a saved place such as `{"go":"door"}` in place of a turn. Tracking pauses during manual movement. Choose `follow` (default), `hold` or `restore` at the end. Follow mode alone does not confirm a face was detected.

By default the response includes a `log`. With `async=true`, `accepted` acknowledges receipt. Read `dock.status` with `since_seq` set to `started_seq`, then use the last response's `latest_seq`. If `log_gap=true`, check the snapshot for current state because history is incomplete. The client reads `motion_log` on request. Events are not pushed into calls. For Debug Flow BLE sequences, async acceptance instead returns a stable job_id; read dock.status → flow_jobs or the flow_job event in dock.telemetry. accepted means admitted, not a motor write; motion_finished means measured completion of the vendor route, not necessarily that DockKit has reconnected. Use ready/flow_reconnecting before a subsequent motor request. Explicit finish:follow or finish:restore retains tracking behavior.

## Composing and reusing motion

Use `dock.library` to save a fragment, then `dock.sequence` to compose, save and replay a new program.

```json
{"action":"save","name":"arc","steps":[{"yaw":6},{"yaw":4}]}
```

```json
{"steps":[{"use":"arc"},{"yaw":-10},{"yaw":-10},{"use":"arc"}],"save_as":"sweep","finish":"follow"}
```

```json
{"steps":[{"use":"sweep"}],"async":true}
```

- Library actions are `list`, `get`, `save`, `replace` and `forget`. Stored programs contain flattened copies of steps. Places remain session-local. A lone `use` inherits stored finish and continuous settings unless overridden. A composite uses the outer settings. `save_as` stores on success, or acceptance for async routes.
- `continuous` defaults to true. Compatible collinear legs merge, with rest verification and trim at the end of a motion block. Reversals still decelerate. Saves, waits, tracking switches, roll and other non-blendable operations split blocks. Set false for verified stops. Up to 128 expanded steps and a 110 s planning budget, subject to command timeout and stand limits.
- Immediately after `{"track":"follow"}`, insert `{"wait_for":"face","timeout_s":5}` for local feedback. Also supports `empty` and `speaker`. Timeout stops the route in hold.
- With both telemetry permission and automatic replies enabled, successful tool responses include a compact `dock_live` snapshot with recent measurements, sample ages and events. These are stand coordinates. Use `dock.telemetry` for paginated history. There are no unsolicited updates between calls.

Debug recipes use 2–3 signed offsets from the start, ending at zero. Each change spans 3–180° yaw or 3–90° pitch in 0.3–10 seconds. For example, yaw `40,0` turns out and back with one move per target.

**Debug only:** `dock.capabilities` lists registered tools. `dock.velocity_lab` runs explicit native DockKit turn/shake experiments in hold with either level portrait or landscape (yaw or pitch; degrees and optional speed_deg_s are strings). Its measured extrema, residual and rest confirmation are diagnostic, not a promise of exact positioning. It never changes firmware or stand limits. `dock.recipe` records and replays custom gestures; recording a gesture physically moves the stand. On Flow 2 Pro, `dock.flow_snapshot` pauses tracking temporarily to read Bluetooth state, and `dock.orientation` physically rotates the mount between portrait and landscape. If a rotation was not confirmed, check the mount before trying again.

## Limits and release checks

Local following can work without a call. The call avatar does not send an image of the room. Search does not send photos; `dock.inspect` does. `dock.place` saves a direction, not a floor plan.

The [faster search path (Russian)](2026-12-20-Flow-find-after-64.ru.md) uses the last known direction of the target to choose its first pass. Its actual speed on hardware after build 64 has not been measured. [Autonomous room scanning (Russian)](DockKit-Research-2026-12-20/README.md) remains research. The phone must stay mounted; walking it around the room is not part of the plan.

Before release, verify on both stands that the switch starts disabled, unlocks on first detection with Settings closed, and remains available during hardware pause, after disconnecting, and after restarting the app. Change the setting with no stand connected, then reconnect and verify the saved choice. Repeat in Classic and Modern. Check camera permission denial and confirm that telemetry is independent of local following. Verify physical movement and fresh readings with the [monitor and diagnostic log (Russian)](DOCKKIT.ru.md); a working switch alone does not prove that the motors moved.

### Physical orientation and movement scripts

The same yaw, pitch and relative roll commands apply in the current physical portrait or landscape mounting mode. The motor frame is defined by gravity, not display rotation; ordinary movement scripts preserve the mounting mode. Only the separate explicit `dock.orientation` command changes it. Real accessory limits, fresh feedback and stationary verification still apply. Flow 2 Pro vendor roll uses an orientation-relative zero; a roll step with `wait_s` holds the requested angle before returning. On the tested physical iPhone, portrait roll 8° with a 0.8 s dwell, native pitch shake and native yaw shake all completed without an orientation change. Hardware and firmware variations require their own validation.

## Engineering reference

- [Motor diagnostics and physical-device results](FLOW-MOTOR-DIAGNOSTICS-2026-12-30.md): measured yaw, pitch and roll, feedback, transport handoffs, regression tests and remaining limitations.
- [Older BLE experiments](DockKit-BLE-Experiments-2026-12-24/README.md): standalone research tools, not bundled in Pal Again.
- [Telemetry research (Russian)](MUSE-REALTIME-TELEMETRY-RESEARCH.ru.md) and [proposed strategy (Russian)](MUSE-REALTIME-TELEMETRY-STRATEGY.ru.md): draft design, not a claim that push telemetry is implemented.
