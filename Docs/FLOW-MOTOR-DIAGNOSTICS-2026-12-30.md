# Flow 2 Pro motor diagnostics — 2026-12-30

## Read-only observation, 21:24–21:26 local time (UTC+03)

Local branch: `fix/dockkit-continuous-turns`, base `42aeb3a` plus the subsequent experimental implementation. iPhone 15 Pro Max, iOS 27.4, Pal Again 2.2 (20), Flow 2 Pro firmware 5.50.80. The existing Debug laboratory run was observed via a fresh copy of `PalDockRaw.jsonl` from the app container using CoreDevice; no new motor commands or application installation were performed for this observation.

| Event | Seconds from trace start |
|---|---:|
| DockKit reported Docked | 0.081 |
| hold request / success | 3.131 / 3.137 |
| `dock.flow_lab` pulse request (20 deg/s) | 4.329 |
| CoreBluetooth powered on; scan started | 4.391 |
| Connected PTZ, battery and HID Flow counts | 0 at start, midpoint and end |
| End scan: `flow_not_discovered` | 16.434 |
| Command result: `command_sent=false`, `ok=false` | 16.443 |
| DockKit status confirmed hold | 29.487 |

103 advertisement observations: 65 connectable, 38 not connectable; none matched the existing Flow/Dock name predicates. No GATT connection, status request, handshake or motor write was recorded. 3,050 gyro samples: maximum absolute vertical angular velocity 0.187 deg/s; maximum absolute individual axis rate 0.239 deg/s. DockKit motion samples (468): yaw range −0.516 to −0.344 degrees, pitch 1.261 degrees, roll 0 degrees. These are stationary measurements, not a motor speed calibration. No stand motion error was reported in the recorded health events.

Earlier same-day archived traces contain a successful path: `retrieveConnectedPeripherals` found one named Flow and PTZ service 3366, followed by discovery of the 2726 characteristic and handshake. One older run reported `roll_returned`, another `roll_feedback_unavailable`. In the current run the failure is upstream of motor control, so it cannot establish whether opcode 96/2 or a particular motor works.

## Next diagnostic separation

1. Establish the identified vendor channel with a read-only `dock.flow_snapshot` and status/angle response before attempting another rate experiment. Keep DockKit and phone Bluetooth enabled normally; avoid parallel BLE clients and parallel motor commands.
2. If the vendor channel is not visible, compare the identity and service discovery across the existing paired connection and advertisements. Do not select an unrelated nearby peripheral or infer a motor failure from a discovery failure.
3. Review the velocity-lab success predicate independently: the current rolling-path result is based on return-to-origin and missed-target state; a pulse can theoretically return successfully without measurable motion. Use actual Core Motion response and direction reversal to classify motor-execution success separately from successful transport/return.
4. Only after a verified channel and safe physical setup, use isolated axis tests and record requested vs measured velocity, acceleration, reversal, stop and final error. DockKit and vendor BLE are different control paths. Keep motor limits and recovery conditions intact pending evidence.

No source changes, firmware changes, or live movement were made by the observer. Raw device capture is local only; do not commit logs containing incidental peripheral or vision data.

## Follow-up, 21:28–21:32 local: vendor connection and direct velocity confirmed

The owner confirmed the separate vendor Bluetooth entry was connected in iPhone Settings. The [Insta360 manual](https://onlinemanual.insta360.com/flow2pro/en-us/operating-tutorials/connect-install/bluetooth) distinguishes two Bluetooth identities, with and without “Dock”. Apple [documents](https://developer.apple.com/documentation/corebluetooth/cbcentralmanager/retrieveconnectedperipherals%28withservices%3A%29) that the connected-peripheral query filters by GATT services, and a local app connection is still required. Thus an empty service query is not evidence that the system Bluetooth entry is disconnected.

On the next app launch a read-only snapshot succeeded: one connected PTZ candidate, service 3366, valid 2726 characteristic, handshake, battery 97%, landscape, mounted, no stall/thermal/imbalance flags; all three angles returned. No pairing reset or Bluetooth toggle was needed. Short and expanded CoreBluetooth UUIDs compared equal on the local macOS SDK; this does not prove identical behavior of the iOS service cache.

Direct signed yaw velocity steps (96/2, 250 ms each, positive then negative, followed by neutral and position return) then succeeded in three separate runs on the existing build.

| Requested absolute rate, deg/s | Peak measured, deg/s | Physical excursion, degrees | Integrated yaw residual at reply, degrees | Motor interval including return, seconds |
|---:|---:|---:|---:|---:|
| 20 | 17.80 | −3.90 | −0.14 | 1.230 |
| 30 | 27.56 | −6.63 | −0.10 | 1.380 |
| 40 | 34.49 | −7.68 | 0.00 | 1.476 |

All three replies reported actual transmission, sign change, return and success, then final hold. The yaw integral comes from an independent phone gyro stream, projecting its angular rate onto gravity; it is not a vendor setpoint. These short pulses establish direct yaw velocity control, not the maximum steady velocity or behavior on other axes.

The Debug implementation now distinguishes actual movement/reversal from a successful return and records each velocity sample. It also distinguishes the vendor identity from DockKit by serial suffix and remembers a verified vendor UUID for future local retrieval. Device build succeeded; later snapshot also succeeded, but use of the cached UUID under a missing service query is not yet physically verified.

The owner then clarified the priority: native DockKit yaw/pitch without application-generated acceleration/braking, before more vendor BLE exploration. The previous fastest-position 360-degree test is documented in FLOW-COMMANDS-AND-MOTION.ru.md. Apple supports direct [angular velocity](https://developer.apple.com/documentation/dockkit/dockaccessory/setangularvelocity%28_%3A%29), distinct from a timed orientation move. Proceed with separate bounded physical tests of this path, within reported maximum speed.

## Native DockKit velocity laboratory, 21:34–21:39

The previous `setOrientation` circle had 359.3 degrees of travel, 6.858 seconds from request to reply, about 6.235 seconds with gyro speed above 5 deg/s and a 96.85 deg/s peak. The new local Debug-only experiment uses one positive or negative `setAngularVelocity` at reported maximum and one zero command, not interpolation or custom acceleration. The firmware still determines acceleration and braking.

90-degree pilot: DockKit reported 2 rad/s (114.59 deg/s). The independent gyro showed a transient 127.41 deg/s peak, sustained speed around 115 deg/s, final integrated angle 98.90 degrees and encoder yaw 97.29 degrees. A 5-degree stopping lead was insufficient. Near the main stop the gyro showed an overshoot and brief reverse motion; a small later movement was also seen. There was no BLE handoff.

First 360-degree attempt: the local MainActor sampling loop stopped early on `inconsistent_motion`, at an internal integrated 153.67 degrees. The separate gyro stream remained healthy, measuring about 173.25 degrees at stop dispatch and 191.55 degrees integrated after settling (encoder 192.87 degrees, starting yaw 1.89). The zero command succeeded and later hold was reported, but the run did not complete a circle. This is evidence of a sampling/timing problem, not proof of a hardware limit. A callback-based dedicated Core Motion queue is now used to integrate every sample, maintaining a freshness and deviation guard. The next test must confirm the full circle and final rest before treating the profile as usable.

The owner also clarified that expressive, fast motions should coexist with optional tracking. Acknowledgment of a request and completion of physical motion are distinct events. In future BLE work, test early DockKit reconnection only for finite, self-contained position programs whose completion and stop are verified; a streaming velocity command must keep an active stop path. Do not run simultaneous competing motion controllers or erase the independent follow/hold state.

Targeted simulator suite: 74/74 MuseDock tests passed after documenting the existing Debug command in PalCommandBook; before that, one reference-coverage test correctly identified the missing entry. The original 90-degree and first circle runs were on a physical iPhone, not a simulator.

## Sustained native velocity, 21:40–21:45

With dedicated sensor sampling, a single native angular-velocity command physically stopped after about two seconds (210.7 degrees total), well before the 360-degree target. The independent gyro and encoder showed sustained ~115 deg/s until the stop, with no sensor dropout. The application subsequently sent neutral; this establishes a limited command lifetime on the tested device/firmware, not a universal documented DockKit watchdog interval.

Two further runs produced an immediate SDK return but no movement within the former 0.8 s onset check. In one, there was a late physical movement at ~3.5 s after dispatch, despite neutral having been issued; final encoder yaw was ~13.9 degrees. This is why an initial brief stillness cannot be reported as verified completion. The lab now waits up to five seconds for measured onset without repeating nonzero commands, then renews the same setpoint every 0.8 s while foreground, ownership, orientation and live feedback are valid. Post-stop monitoring requires independent gyro rest and fresh encoder rest; on a no-start failure it also checks for delayed execution and only sends neutral again. These are local Debug bench safeguards, not production movement speed caps.

### Successful 360-degree native velocity test

- Commanded 114.5916 deg/s, the reported yaw maximum of 2 rad/s.
- Same speed renewed at measured angles 81.09°, 173.96°, 266.63°, without neutral between renewals.
- Neutral sent at 347.75° (13-degree lead).
- Dedicated queue integrated **363.10°**, independently corroborated by the separate gyro callback stream (363.106°).
- Actual physical motion above 5 deg/s: **3.536 s**; old fastest-position path: 6.235 s. Reduction 43.3%.
- From dispatch to verified rest: 4.396 s; peak transient 148.26 deg/s, steady interval ~115 deg/s. Peak is observed transient, not a supported setpoint.
- Verified final rest: true. Later DockKit status hold; encoder yaw 365.10° vs 0.86° before the test, a separate ~364.24° measurement.
- No vehicle/stand vendor BLE switch, no soft-limit raise or firmware modification.
- Targeted simulator tests: 74/74 passed with these changes.

A separate Debug Flow route now supports `async: true` with stable job_id; job state survives the expected DockKit disconnect. Acceptance is not claimed as movement. The user can read flow_jobs via dock.status and flow_job telemetry; the exclusive BLE transaction still completes/stops before the next motor owner begins. Earlier reconnection during a self-contained finite movement remains an experiment, not a claimed feature. The upstream protocol map at commit 6a32fa2 lists ANGLE_SEQ_SET = 99 but does not provide an encoder or payload format. Do not send guessed motor sequences.

## Second axis, fast reversal and async vendor route, 21:46–21:50

Direct native pitch: +12 degree target, 45.84 deg/s requested, 48.65 deg/s peak, 12.55 degrees measured from gravity and gyro, verified stationary. Motor interval including verification 1.17 s.

Direct native yaw gesture: requested ±40 degrees, 114.59 deg/s, no zero setpoint between the two signed reversals. The phone measured +47.73 and −46.17 degrees, 140.23 deg/s peak, 2.530 s of actual motion (>5 deg/s), 3.134 s from request to verified rest. Final offset +10.16 degrees, too large to advertise as precise. The main-actor control loop had a 156 ms scheduling gap (−24.4 to −5.1 degrees before neutral), so a separate high-priority worker now owns velocity dispatch and uses the independent Core Motion sensor. A cancellation lease, foreground notification and neutral on every exit preserve the stop path. The user can choose hold, and other motor operations must not compete with the lease.

Physical async vendor route: 3-degree roll then return, followed immediately by a queued native 5-degree yaw/home route. Initial accepted reply arrived 57 ms after request; flow_job became motion_finished 2.148 s after request with returned=true. Subsequent native route started about 10.97 s after the BLE completion, finished 1.728 s later with two legs; final status was hold with flow_reconnecting=false. The stable job ID remained readable after reconnection. Vendor UUID was verified and remembered. This decouples agent acknowledgment and physical completion, but does **not** yet eliminate the reconnection delay.

Follow/hold remains separate. Explicit follow is restored after a normal transport interruption when safe, rather than interpreting a transport pause as an intentional hold; explicit hold, stop, or fault override that restoration. This regression fix is awaiting device verification.

## Independent worker, 21:52–21:54, and early release, 21:54–21:55

The high-priority native velocity worker owns the SDK motor writes separately from rendering. Its measured yaw shake, requested ±40 degrees at 114.59 deg/s, reached +37.52 / −38.65 degrees, returned to −5.36 degrees (still not precise), and reversed twice without an intervening zero command. Actual motion >5 deg/s was 2.042 s; command to confirmed stationary encoder and IMU was 2.724 s. The prior main-actor run took 2.530 s actual and overshot the extreme angles. The largest logged worker sample gap was 41 ms (logging intentionally limited to approximately 35 ms; sensor samples arrive independently). Pitch shake requested ±12 degrees at 45.84 deg/s, reached +11.97 / −11.06 degrees, peak 61.10 deg/s, final −1.85 degrees and confirmed rest. This establishes sharp signed velocity reversals for both native axes. The transient peak is not a requested speed or an enforceable hardware guarantee.

The local Debug command `dock.velocity_lab` exposes these bounded experiments to Muse without changing the existing smooth `dock.sequence`/gesture behavior. It requires foreground, hold, telemetry, and a level landscape phone; action turn or shake, axis yaw/pitch, degrees as a string, optional speed_deg_s string. Example: `{"action":"shake","axis":"yaw","degrees":"40"}`. Read measured_deg, minimum_deg, maximum_deg, peak_deg_s and rest_verified. A successful diagnostic indicates verified movement and stopping, not exact angle tracking. Do not repeat uncertain movement. The existing hold command cancels the exclusive velocity lease. The production Release branch is not changed by this lab.

### Early BLE disconnect experiment

A small, finite vendor yaw position target of 5 degrees was sent using the already validated 96/1 format after the physical prechecks and successful GATT handshake; no raw bytes were guessed. The verified stored vendor UUID was used. The app closed the vendor session 61.7 ms after the write, before physical motion started, without sending neutral for this particular finite position target. Independent Core Motion measured movement onset 98.6 ms after write, last sample above 1 deg/s at 855.6 ms, physical travel −5.02 degrees in the first four seconds (vendor yaw sign is opposite the phone gyro/DockKit sign for this rig). The motor therefore finished the finite motion after the app released BLE. First DockKit motion sample arrived 9.225 s after write, and the later status reported ready/hold. Phone yaw remained approximately −4.95 degrees from the original point; DockKit's encoder reference was reset near zero by reconnect, confirming that a gyro-based reference must be maintained across the handoff rather than comparing encoder angle numbers directly.

This confirms the principle on **one finite 5° yaw move**, not long or multi-waypoint moves, not roll, and not a persistent speed command. In this experiment early release saves overlap with physical travel but the ~9 s reconnection delay itself remains. For a full expressive routine, command 99 needs a verified finite-program packet format, or keep one vendor connection for the full route. Early-release testing is local-only and is not exposed as a generic production command.

Final verification: signed iPhone simulator suite executed 344 tests with zero failures; the separate unsigned simulator invocation hit the expected Keychain entitlement error (-34018) in two unrelated credential tests. Native Debug device build succeeded and installed on iPhone 15 Pro Max. Protocol smoke passed (pairing v5, BLE framing, gadget extension core and 17 Muse reply scenarios). The physical device returned to the normal Pal Again screen after the lab. No production main push, force-pull, pairing reset, or radio reset was performed; existing local changes are preserved.

## Independent Muse assistant live validation, 22:10 local

Muse assistant tested the registered `dock.velocity_lab` tool directly from Muse, independently of the local Debug launch harness. Reported successful yaw shake at 40°: extrema −40.3° / +36.5°, peak 137.6°/s, rest verified, residual 0.42°. Full yaw turn: 357.0°, peak 130.2°/s, motion_ms 3956, rest verified. This confirms that Muse can invoke the tool. Yaw code and maximum rate remain unchanged.

A pitch shake at requested 20° and default maximum failed: reported physical pitch +29.5°, exceeding the reported +27.5° limit; Muse assistant explicitly stopped and returned to pitch 1.8° using existing controls. Full native pitch speed is therefore not qualified; the earlier successful pitch trials were at 0.8 rad/s (45.84°/s commanded). The cause was an insufficient reversal lead and unqualified default maximum on a bounded axis, not a yaw problem.

New pitch velocity planning uses the current encoder's physical range, the existing 7° safe-pitch reserve plus 2° planning reserve for reversal, and reduces requested amplitude when the current origin leaves insufficient room in either direction. It limits direct pitch rate to the independently tested 0.8 rad/s until a higher rate is physically qualified. Reversal lead scales with applied speed; the worker checks absolute physical pitch and projected travel before a hard stop against the hardware range. Return after a fault is allowed only with fresh independent gyro/encoder rest, no device error, valid in-range pose and sensor agreement, and uses bounded native position control on pitch alone (preserving yaw). Unverified or out-of-hardware-range positions are left in hold rather than automatically driven. The returned JSON distinguishes original requested angle, effective angle and qualified pitch rate. Physical retest requested after installing the corrected build.

## Independent Muse assistant pitch retest, 22:31 local

Muse assistant reported the station initially ready, at pitch 1.9°, no error. These are physical-device measurements reported by Muse assistant through the registered Muse tool, not simulator measurements or an independently retrieved raw trace.

| Requested amplitude | Applied amplitude | Commanded rate | Peak gyro rate | Relative extrema | Residual | Motion / braking | Verified rest |
|---|---|---|---|---|---|---|---|
| 12° | 12° | 45.8°/s | 59.6°/s | −11.2° / +12.5° | −1.79° | 1951 / 860 ms | yes |
| 20° | 18.44° | 45.8°/s | 56.7°/s | −16.4° / +17.3° | −4.60° | 2203 / 771 ms | yes |

Both had two reversals, no reported at-limit or inconsistent-motion errors. The second ended at absolute pitch −4.4°, so transport and rest succeeded but return accuracy did not. The amplitude adaptation and qualified pitch rate are confirmed; maximum pitch rate is still unqualified. The remote Muse invocation and the local physical-device measurements are evaluated independently. A single feedback-confirmed pitch trim is being tested separately, preserving the sharp stroke, recording its original residual and keeping the original starting angle as the target rather than forcing absolute zero.

22:35: added the single stationary feedback trim only after a successful pitch gesture when the raw residual exceeds 2°. The initial pitch is the target; encoder and independent gravity measurement must agree, with a valid safe range. No blind retries. Raw stroke residual and braking duration remain separate from final residual and trim duration. Cancellation is checked by the existing move/session path, including during the trim. 75/75 targeted simulator tests passed; signed Debug device build succeeded, installed and launched on iPhone 15 Pro Max. Physical validation requested from Muse assistant through Muse; not yet confirmed.

## Independent Muse assistant final pitch trim verification, 22:39 local

Muse assistant reported one physical-device test, no repeats: start absolute pitch −2.86°, ready/hold, verified stationary, no error. Requested and applied amplitude 20°; relative extrema −18.10° / +18.92°. The sharp stroke itself ended at −3.54° relative to start. A single feedback trim took 1014 ms and returned the independent motion measurement to +0.43° (absolute error 0.43°); final encoder pitch −2.52° (0.34° from start). pitch_trim_verified=true, rest_verified=true, error absent, hold restored. The previous 4.60° residual was observed on a separate run; within this run the correction reduced 3.54° to 0.43°. This verifies the trim on the mounted Flow 2 Pro with the current Debug build, not qualification of higher pitch speeds or generalization to other accessories. No further movements requested. Source: the remote Muse assistant’s result at 22:39, not an independently retrieved raw capture.

## Additional independent Muse assistant coverage, 22:41 local

Muse assistant reported a further 12° pitch gesture (extrema −10.7/+10.8°, residual +0.36°, trim 1013 ms, motion_ms 2764, rest confirmed). A 40° yaw shake reached −33.6/+38.6°, peak 129.9°/s and rest confirmed, but residual −6.25°. A four-leg continuous route yaw −90/+90, pitch +15/−15 reported finished in 6581 ms with end correction; Muse assistant saw yaw −87.4° and return −7.5°, but encoder event snapshots only showed pitch −2.2/−0.2/−1.1°. These sparse snapshots do not prove missing pitch travel; they also do not prove the endpoints occurred. Therefore success needs per-stroke independent evidence, not merely the final result.

Implemented a single measured yaw return analogous to pitch (original unwrapped heading, no pitch command, agreement between fresh encoder and gyro, bounded correction, no retries), with stroke residual and trim metrics. Continuous mode now rejects missing gravity samples, records explicit requested and measured endpoints plus independent pitch and yaw verification at each stroke, and rejects unconfirmed travel rather than reporting a planned endpoint as measured. Final correction remains permitted only after actual travel or target confirmation. Tests include a 15° pitch request with a simulated 2° response that must not pass, and agreeing/disagreeing yaw correction examples.

Outstanding backlog from Muse assistant: qualify a higher pitch rate with separate bounded experiments (not defaulting to the failed maximum); opt-in expressive completion without precise trim; multiple signed pitch reversals in one finite command; roll dwell; actual push telemetry. Static audit shows roll dwell already parses `wait_s` between vendor roll steps in the current source and has a unit test; physical validation remains needed. Dock live metadata currently attaches to command replies through IOSCommandRegistry.liveDockFrame, not unsolicited events; design push separately around a supported transport and permission rather than silently sending high-frequency personal sensor data. Separately investigate opcode 99 only from verified captures. Do not overlap remote and local motor commands.

22:44: signed Debug device build succeeded and launched on the iPhone; 77/77 targeted simulator tests passed. Muse assistant was asked to run one yaw shake and, only after verified rest and residual ≤3°, the previous four-leg continuous sequence. Results pending; no concurrent controller.

## Independent monitoring, 22:48 local

The owner clarified that the assistant should exercise **Muse command selection/registration/composition**, while a separate local observer captures motor measurements from the iPhone. Direct CoreDevice copy of the existing `Library/Caches/PalDock.log` showed connected/ready, hold, no motion error, zero motion between sparse health samples, and registration accepted. The previous short full trace (`PalDockRaw.jsonl`) was stale because ordinary launches do not set the 120 s trace flag.

Added a Debug-only independent continuous motor projection in `Library/Caches/PalDockMotorTrace.jsonl` (two files, each at most 2 MiB; previous rotation in `PalDockMotorTrace.previous.jsonl`). It records encoder states, motor requests, worker sensor samples, results and selected stroke feedback, never arbitrary request/reply bodies, vision data or identities. It requires no special app launch argument and is not sent to Muse. The existing explicit raw trace remains separate. 78/78 simulator tests passed including projection privacy checks; signed device build installed and normal launch verified. Direct CoreDevice copy of the new file returned 49 valid records, including fresh three-axis positions and zero angular velocities, no error, while the device remained in hold. This verifies direct capture, not a new motor execution. Muse assistant was asked only for the exact Muse invocation, result, and time of the next yaw test; the local test harness will independently inspect measurements before the next route.

To retrieve without interrupting operation:
```sh
xcrun devicectl device copy from --device <device> --domain-type appDataContainer \
  --domain-identifier com.exrector.MuseGadgetLegacy \
  --source Library/Caches/PalDockMotorTrace.jsonl --destination <local-file>
```

## Remote invocation vs. physical execution, 22:55–23:00

A direct motor trace captured while waiting for the remote assistant contained 1773 records, including 1771 encoder samples and only initialization/rest events; no velocity start/result or motor request. All axis rates were zero. This distinguishes receipt of a remote request from actual execution. The remote assistant requires owner authorization for external test requests; no attempt was made to bypass that boundary. Local motor monitoring remains independent.

## Independent yaw trim confirmation, 23:03 local

Muse assistant invoked `dock.velocity_lab {"action":"shake","axis":"yaw","degrees":"40"}` through Muse. The raw local motor projection was retrieved independently without restarting the application: the standard CoreDevice copy stalled twice, but the previously paired user's iOS remote rootless tunnel and app-specific House Arrest/AFC read-only session successfully copied `Library/Caches/PalDockMotorTrace.jsonl` (1,063,712 bytes, 4036 records). This confirms that an alternate authorized app-container read path works when the normal file service stalls; no device daemon restart or pairing change was performed.

The 92 local worker samples observed −46.95°/+43.14°, peak 137.27°/s; exact callback extrema in the result −47.04°/+43.26°, peak 137.49°/s. Two signed reversals and neutral stop recorded. Sharp-stroke residual +9.9509°, then one yaw-only correction command −0.179 rad, independently measured −0.15649 rad by its position-turn guard; final relative gyro residual +1.0848°, trim 1232 ms, total motion/settle 4433ms, braking 1277ms, rest verified true. Encoder initial yaw 0.014 rad (~0.80°), final 0.032 rad (~1.83°), velocities zero, no motion error. Pitch remained within ~0.46° of initial value. Muse assistant's result matches the captured local JSON exactly. This establishes successful horizontal return; overshoot of the desired ±40° stroke remains a separate tuning improvement. Next single mixed route requested through Muse, with the new local per-stroke feedback and no repeated moves on error.

The fallback reads only the project's authorized app container via the already configured trusted iPhone connection, with `HouseArrestService.create(rsd, "com.exrector.MuseGadgetLegacy")` and `get_file_contents("/Library/Caches/PalDockMotorTrace.jsonl")`; raw records stay local. No credentials or pairing material is copied.

## Independent mixed-route verification, 23:10 local

Muse assistant invoked `dock.sequence {"steps":[{"yaw":-90},{"yaw":90},{"pitch":15},{"pitch":-15}],"continuous":true,"finish":"hold"}` after owner confirmation. Direct local app container read via the previously verified House Arrest/AFC path returned 4922 records. All four strokes have actual IMU feedback; the result does not rely on reported planned positions.

| Step | Target yaw / pitch | Measured IMU yaw / pitch | Confirmed |
|---|---|---|---|
| 0 | −88.85° / −1.49° | −86.02° / −2.05° | yes |
| 1 | +1.15° / −1.49° | −2.85° / −1.67° | yes |
| 2 | +1.15° / +13.51° | −3.03° / +11.57° | yes |
| 3 | +1.15° / −1.49° | −3.41° / −0.08° | yes |

At the pitch apex, the asynchronous DockKit encoder snapshot was still at +1.5° with 76.4°/s angular velocity, while the independent phone gravity reading was already +11.57°. Later encoder samples reached +9.74°. Consequently the earlier sparse logs were insufficient evidence for or against pitch execution; the new frame records both sources and verifies motion explicitly. A final yaw-only trim of +0.065 rad returned the measured pose to yaw +0.4°, pitch 0°, zero rates, hold. Total 6514 ms; no error. Final correction took about 1.014 s. This completes the initial yaw/pitch feedback repair; precise and expressive completion modes remain a separate usability improvement.

Next, roll dwell: the existing `wait_s` parser already mapped pauses to a vendor waypoint. Its prior dwell timer could count time through a brief tracking deviation. Changed it to require uninterrupted confirmed position and rest, reset the dwell on any failed observation, and keep the existing deadline. Extended the local motor log with sanitized vendor angle/gravity samples, commands, completed dwell and result (not raw BLE identities or frames). Test added for interrupted dwell. The existing `full_yes` gesture is registered and unit-tested for two buffered pitch extremes and level return; physical testing is separate.

23:13: 79/79 focused tests passed; signed Debug build installed and normal launch verified. Independent health sample showed idle/ready/no fault but gravity Y approximately −1 and X near zero (physical portrait). Requested a single 8° roll, 0.8 s dwell and return only in safe landscape hold; no automatic orientation change. Physical roll verification pending.

## Orientation-invariant control, 23:15–23:21 local

Owner explicitly requires identical command/script semantics in portrait and landscape, without a forced toggle. Audited landscape assumptions in native velocity, vendor direct velocity, relative roll/dwell and post-roll rest. The gravity-based motor frame now projects gyro rates onto stand yaw/pitch/roll rather than using phone X/Y as motor axes; all four cardinal mount orientations are unit-tested, including inclined yaw and cross-axis decomposition. Automatic initial landscape homing policy is unchanged to avoid surprising reorientation; explicit recovery accepts either cardinal level, and scripts do not issue the portrait/landscape toggle.

Independent read-only portrait vendor snapshot via local registry: mounted=true, landscape=false, roll=0 rad, pitch=0.00710 rad, yaw=0.10865 rad, battery 100%, no unsafe flags. This establishes vendor angle coordinates are relative to the current mounted mode, not an absolute 90° offset. Updated relative roll, pulse and center references to preserve the reported mode and compare phone gravity against the starting orientation. Portrait centering uses a finite zero-angle vector instead of an unqualified orientation-changing opcode. Signed build succeeded; 80/80 focused tests passed.

First direct portrait roll+dwell (8°, 0.8 s, return) physically reached 8.00° confirmed by the phone gravity and reported 8° vendor angle; peak roll rate 16.13°/s. At 1514 ms phone angle 8.002°, almost zero rate; then CoreBluetooth temporarily had no write credit even though IMU age 0.006s and vendor status age 0.80s. Old guard misclassified this as lost feedback, returned roll_feedback_unavailable, and no next move sent. Automatic bounded recovery independently returned vendor roll/pitch/yaw to zero using finite motion in portrait, phone level error 0.50°, DockKit ready/hold confirmed, portrait unchanged. The 8° portrait motor itself is proven; requested dwell/return in the original transaction was not.

Removed the credit requirement from incoming measurement processing, only dispatch on actual credit, hold current target while backpressured, independently retry read frames during the existing feedback timeout (never resend a motor command), avoid stale feedback requests, and check credit per frame. Re-test only after verified rest and the recovered portrait pose.

Second dwell attempt after treating credit deferral separately timed out because multiple status requests could consume the only BLE write credit and starve angle reads. Recovery independently logged rest verified, portrait still physically vertical. Changed feedback scheduling to one pending angle read per sample, giving status a rate-limited slot when stale and transmitting the pending angle via CoreBluetooth's write-ready callback or bounded read-only retries, never repeating a motor setpoint. 80/80 focused tests passed; signed Debug build succeeded.

**Physical portrait tests on the final build, 23:25–23:27 local:**
- Flow roll +8°, dwell 0.8 s, return: target reached 8.01059°, verified consecutive dwell 0.81218 s, roll peak 16.405°/s, motor interval 2613 ms, returned=true, success. Vendor status remained portrait; DockKit reconnected, gravity Y approximately −1, X near zero, rest verified. No explicit orientation toggle.
- Native DockKit pitch shake ±12°: 45.8366°/s requested, peak 60.927°/s, extrema −10.521/+11.073°, raw residual −3.0019°, verified trim to +0.4077°, 2857 ms including trim, two reversals, rest verified.
- Native DockKit yaw shake ±40°: 114.5916°/s requested, peak 136.247°/s, extrema −41.960/+45.478°, raw residual +12.806°, one verified trim to +2.069°, total 4953 ms, rest verified. Overshoot/trim duration remain further tuning targets.

All three ran in the same physical portrait mode, with the same registered motions and no orientation-specific request syntax. Landscape was physically confirmed earlier; orientation invariance is tested in the new code for all four cardinal orientations, but a final-build physical landscape regression is still pending when the owner next chooses that mode. Ordinary app launch restored, Muse assistant asked to compose the portrait roll dwell through Muse independently. No assumption that untested commands/other stand firmware are qualified.

23:28: full signed simulator regression suite passed, 350 tests, zero failures.

## Muse assistant natural-language composition in portrait, 23:31 local

Muse assistant independently converted the request "tilt your head sideways by 8°, hold 0.8s, return, without changing orientation" into `dock.sequence {"steps":[{"roll":8},{"wait_s":0.8},{"home":"start"}],"finish":"hold"}`. Owner confirmed the execution in Muse. Direct app-specific AFC read of the ordinary-launch motor trace confirmed 29 BLE/phone samples, max roll 8.02389°, contiguous dwell 0.82557 s, final relative roll 0.17076°, peak roll rate 16.4303°/s, total motor interval 2672 ms; no error, returned=true. Vendor landscape flag remained false. Subsequent independent health sample confirmed portrait, ready=true, busy=false, connected, system tracking false, no motion error. Therefore the same natural-language command composes and executes through Muse in portrait without forced orientation. Final-build physical landscape regression remains pending until that mount orientation is selected. Next requested Muse assistant test: one existing `dock.gesture {"name":"full_yes"}` at verified rest, within current safe buffered pitch bounds; no repetitions on failure.

Publication verification: protocol smoke repeated before push; pairing v5, 10 BLE framing cases, gadget extension core, and 17 Muse public reply scenarios passed.

## Full agreement gesture, 23:38 local

The Muse assistant invoked `dock.gesture {"name":"full_yes"}` once. Direct app-container telemetry confirmed the five logical legs (with internal split pitch strokes for long arcs), current safe pitch target range −31.39°/+20.50°, and two physical pairs of extrema: +18.07° / −29.00°, +18.10° / −29.18°. All stroke-feedback records indicated observed pitch and yaw. The last long movement reached −6.66° before the measured finite final trim to −0.7°; yaw finished at 0°, zero angular rates, ready/hold. Total duration 6855 ms. The subsequent independent health sample confirmed physical portrait unchanged and no motion fault. This verifies the existing full agreement gesture end-to-end on Flow 2 Pro in portrait, not the higher unqualified direct pitch velocity.
