# Muse Gadget SDK upstream migration plan

**Status:** planned; no implementation started  
**Prepared:** 2026-11-27  
**Target:** Pal Again 2.0.3 for required compatibility work; later 2.1 for experimental BLE transport  
**Pal Again baseline:** commit `cb09aec` on `feature/2.0-video`  
**Pinned SDK:** `b11908c3cb2dc77b73358510845735f567d0b670` (2026-11-11)  
**Audited upstream:** `a5f809f621c4cbdbd37336fe17e7cdb74cebf3fe` (2026-11-26)  
**Distance at the audit:** 140 upstream commits

This document is the implementation runbook for the next development pass. It records the research, decisions, file-level changes, tests and release gates so the upstream audit does not have to be repeated before coding.

## Goals

1. Move the existing Wi-Fi/Noise control stream to the current Gadget API contract before Meta removes compatibility with the legacy route.
2. Accept pairing credentials only for the exact Muse servers allowed by the official SDK.
3. Read the Muse's current name through the supported Gadget API.
4. Make the BLE setup advertisement a tested contract so a future Muse app update cannot silently make Pal Again undiscoverable again.
5. Preserve existing users' pairing, node id, Keychain data, chats and permissions.
6. Keep experimental Muse Gadgets over BLE separate from the compatibility release.

## Non-goals for 2.0.3

- Do not replace the existing Wi-Fi/Noise runtime with the new full BLE transport.
- Do not rename existing `homelink-xxxxxx` node ids.
- Do not add firmware update commands; `device.ota` remains unregistered.
- Do not add upstream `link.error_report` without a separate privacy decision.
- Do not mechanically advance the SDK submodule through 140 commits in the compatibility change.
- Do not change the App Store bundle id, Keychain service or pairing reset behavior.

## Why this work is required

### Control stream migration

Official upstream commit `4b9aba4` / PR #515 moved the device control stream:

| | Legacy Pal Again | Current SDK |
|---|---|---|
| Noise service | daemon, value `0` | gadget, value `6` |
| HTTP path | `POST /link-control` | `POST /api/gadget/control` |
| Fallback | current Pal Again route | none in upstream |

Chat, history, files, token refresh and call requests remain on the daemon service unless upstream explicitly names the Gadget API. Every frame belonging to the control stream must use service 6: the opening application request, body chunks carrying `link.register` / `link.result`, and resets.

### Pairing server allowlist

Official PRs #505 and #507 restrict credentials to:

| Field | Allowed non-empty value |
|---|---|
| `api_url_v2` | `https://api.muse.ai` |
| `api_url` | `https://hatch-api.meta.ai` |
| `noise_host` | `hatch.metaaivm.com` |

An empty value means the corresponding default. Do exact string comparison: a sibling hostname, alternate path, query, port or merely similar suffix is not allowed. A new invalid provisioning command must be rejected before credentials are stored. An invalid value already present in older storage must be ignored in favor of the default.

### Pairing advertisement

The official setup service UUID is:

`7fdd3d1c-38ea-46cf-8b46-314ecf5f240c`

Pal Again formerly advertised only its local name. A current Muse app then rejected it before reading `device_info`, showing:

> Couldn't connect to device  
> This gadget needs a firmware update before it can be set up. Update its firmware, then try again.

Build 17 fixed the failure by advertising the service UUID and reporting a semantic firmware version. The next pass must turn that behavior into an explicit regression test.

## Phase 0 — preflight and branch hygiene

1. Start from `feature/2.0-video` at or after `cb09aec`.
2. Confirm `git status --short`; preserve `screens pal again/` and every unrelated user change.
3. Confirm the SDK gitlink is still the expected pin:

   ```sh
   git ls-files -s Vendor/muse-gadget-sdk
   git -C Vendor/muse-gadget-sdk rev-parse HEAD
   ```

4. Fetch upstream refs for comparison only. Do not move the gitlink in the same commit as protocol code.
5. Run the existing baseline:

   ```sh
   ./Tools/run-protocol-smoke.sh
   ```

6. Record the current unit-test count and any pre-existing warnings before editing.

## Phase 1 — add Noise service routing

### Files

- `App/Sources/Protocol/NoiseWire.swift`
- `App/Sources/Protocol/MuseRuntime.swift`
- `Tests/MuseGadgetLegacyTests.swift`
- `Tools/run-protocol-smoke.sh` or its underlying fixture if wire vectors belong there

### Data model

Add a small explicit type:

```swift
enum MuseNoiseService: UInt64 {
    case daemon = 0
    case gadget = 6
}
```

Do not represent the service as an arbitrary integer or string at call sites.

### ServiceRequest protobuf envelope

The current encoder wraps a `ServiceFrame` as field 2 of `ServiceRequest`. Preserve that layout and add:

- field 1, varint: service type;
- omit field 1 for daemon `0`, matching protobuf default encoding;
- include field 1 with value `6` for Gadget API;
- field 2 remains the encoded `ServiceFrame`.

The inbound `ServiceResponse` remains a field-1 payload and does not echo the service type. Do not change response decoding merely because outbound routing changes.

### API changes in `MuseNoiseWire`

Add `service: MuseNoiseService = .daemon` to:

- `applicationRequest`;
- `bodyChunk`;
- `bodyChunks`;
- `reset`.

Change `startControlStream` to:

- path `/api/gadget/control`;
- service `.gadget`.

Every later control-stream body chunk and reset for stream id 1 must explicitly pass `.gadget`. It is not enough to route only the opening request; the VM routes every encrypted service request independently.

### Runtime changes

In `MuseRuntime.swift`:

1. Open the control stream using the new Gadget API route.
2. Send `link.register`, `link.result` and other control messages as Gadget service body chunks.
3. Reset or abandon that stream using Gadget service.
4. Leave ordinary buffered requests on daemon by default.
5. Add an explicit `service` parameter to the internal request function only where needed; avoid duplicating request logic.
6. Keep WebSocket URL, Noise XX handshake and bearer authentication unchanged.
7. Do not fall back to `/link-control`. Upstream deliberately has no fallback, and a fallback could hide an invalid partial migration.

### Required tests

Add exact byte-level tests for:

- daemon application request omits ServiceRequest field 1;
- Gadget request contains field 1 varint `6`;
- control opening request contains `POST`, `/api/gadget/control`, service 6 and `end_body = false`;
- a registration body chunk for stream 1 is also service 6;
- a control reset is service 6;
- a normal `/chat/stream` request remains daemon service 0;
- inbound service responses still decode unchanged.

Use an independent expected byte sequence or decode helper in the tests. Do not test the encoder by decoding it only with production code.

## Phase 2 — strict Muse server policy

### Files

- new `App/Sources/Protocol/MuseServerPolicy.swift`
- `App/Sources/Bluetooth/PairingCoordinator.swift`
- `App/Sources/Protocol/MuseRuntime.swift`
- `App/Sources/Services/CredentialStore.swift` only if migration belongs at the storage boundary
- tests

### Policy

Implement exact constants:

```text
API v2/default: https://api.muse.ai
Legacy API:     https://hatch-api.meta.ai
Noise:          hatch.metaaivm.com
```

Expose narrow functions such as:

- `apiURLAllowed(_ value: String) -> Bool`;
- `noiseHostAllowed(_ value: String) -> Bool`;
- `safeAPIURLV2(_ stored: String) -> String`;
- `safeNoiseHost(_ stored: String) -> String`.

Empty values pass and select defaults. Do not accept values merely because they are HTTPS or under `muse.ai` / `meta.ai`.

### New provisioning

Before saving any part of `provision_v2`:

1. validate all three server fields;
2. if any is invalid, send `error_invalid_host`;
3. do not save tokens, hosts, Wi-Fi values or partial state;
4. keep the setup session available for a valid retry if the pairing protocol permits it;
5. log only a stable error code, never the rejected URL if it could contain sensitive text.

### Existing credentials

At runtime:

- invalid saved `api_url_v2` falls back to `https://api.muse.ai`;
- invalid saved `noise_host` falls back to `hatch.metaaivm.com`;
- do not destroy tokens or force an unpair solely because an old host is invalid;
- optionally rewrite the sanitized record only after a successful connection, so a migration cannot erase the last working credentials before verification.

### Required tests

Cover empty/default, every exact allowed value, wrong scheme, subdomain, suffix attack, port, path, query, case variation, whitespace and non-URL garbage. Test that one invalid field prevents the entire credential commit.

## Phase 3 — supported Muse name lookup

### Files

- `App/Sources/Protocol/MuseRuntime.swift`
- model/UI code that already stores and displays the Muse name
- tests

After the first successful `link.register` response on each Noise session:

1. send `GET /api/gadget/me` using service `.gadget`;
2. use normal device-auth headers;
3. parse `result.muse_name` from the standard response;
4. trim whitespace and accept only a non-empty string;
5. update the displayed/persisted Muse name;
6. on 403, 404, malformed JSON, timeout or transport error, keep the existing name and keep the runtime connected;
7. run the lookup once per session, not on every UI refresh.

This is a convenience lookup and must never gate registration, chat or commands.

## Phase 4 — pairing advertisement contract tests

### Refactor

Move the advertising dictionary construction in `MusePeripheral.swift` into a pure/internal helper that tests can inspect without starting CoreBluetooth.

### Assertions

The test must prove:

- local name is the current device Bluetooth name;
- `CBAdvertisementDataServiceUUIDsKey` contains the setup UUID;
- the advertised UUID equals the GATT primary service UUID;
- `MuseAppVersion.pairingFirmware` is a numeric semantic version;
- no platform prefix such as `ios-` appears in the wire firmware value.

iOS does not reliably expose arbitrary manufacturer data from peripheral advertising, so do not add Linux's `0xFFFF` manufacturer field without a real-device feasibility test. The service UUID is the confirmed compatibility requirement for Pal Again.

### Physical regression

On the iPad 6:

1. remove Pal Again from Muse;
2. remove the saved pairing in Pal Again;
3. start setup;
4. confirm the device appears in Muse;
5. pair successfully;
6. verify the firmware-update error does not appear;
7. repeat once after terminating and relaunching both apps.

## Phase 5 — runtime and backend resilience

Keep server-side failures distinguishable from local protocol failures:

- WebSocket upgrade HTTP 502: record a stable `noise_upgrade_502` diagnostic and retry with bounded backoff; do not clear pairing.
- 401/403 during upgrade: refresh credentials according to the existing flow; do not reuse a rejected bearer indefinitely.
- voice-call route 404: report that calls are unavailable for this Muse account; chat remains usable.
- call receives only silent audio or no completed turn: end cleanly after the existing timeout and record a content-free failure code.
- never include VM ids, tokens, URLs, transcripts, audio or response bodies in telemetry.

Relevant upstream issues at audit time: #529, #512, #508, #310 and #344.

## Phase 6 — compatibility decisions that require no code now

### Node ids

Keep existing `homelink-xxxxxx` ids. Upstream's optional `gadget-xxxxxx` mode is off by default and explicitly preserves stored ids. Changing a paired node id would risk orphaning credentials and chats.

Revisit only for a brand-new pairing format with a tested migration story.

### `device.guide` structured capabilities

The new `capabilities` object is optional. Pal Again's Markdown-only guide remains valid. Consider adding structured iOS capabilities later, but do not combine it with the transport migration.

### Upstream error reports

Do not add automatic `link.error_report` in 2.0.3. Pal Again has opt-in telemetry and App Privacy disclosures. Any upstream error-report port needs a separate data inventory, consent decision and privacy update.

## Phase 7 — experimental full BLE transport (2.1 research track)

The new service UUID is:

`65E6635D-174A-4AF0-805E-D1EDED7C2A63`

It is separate from the setup UUID. Upstream currently marks Muse Gadgets over BLE experimental and gated by the Muse apps.

Do not ship it until all of these are true:

- the production Muse iOS app exposes the BLE gadget path for the test account;
- an iOS peripheral can advertise/setup both required identities within CoreBluetooth limits;
- foreground/background behavior is documented and tested;
- token proof and sealed device session vectors are ported exactly;
- audio, mic, live-call and UI streams have independent conformance tests;
- owner content is unavailable without a matched token proof;
- a disconnect, owner change and Forget clear every protected session;
- no firmware-update command is exposed for an iOS app.

Begin with a separate spike target or branch. Do not place experimental BLE commands in the production registry.

## Phase 8 — SDK pin strategy

Do not update the submodule pointer in the same commit as the Swift transport changes.

Recommended sequence:

1. Port the required contracts from audited upstream commits, retaining Apache notices.
2. Land unit and smoke tests.
3. Verify on physical hardware.
4. In a separate commit, advance the submodule to an intentionally chosen upstream SHA.
5. Review the gitlink diff and rerun all tests.
6. Record the new pin and upstream distance in this document.

The next audit should start from `a5f809f`, not from `b11908c`, and inspect only newer commits.

## Phase 9 — upstream drift automation

Add a free GitHub Actions scheduled job, plus manual dispatch:

1. read the SDK gitlink SHA;
2. fetch `facebookincubator/muse-gadget-sdk/main`;
3. calculate ahead count and list new commits touching:
   - `protocols/`;
   - `linux/src/musegadget/ble_*`, `pair*`, `link_client.py`, `muse_api.py`, `noise/`;
   - `ios/musegadgetstest/`;
4. upload the report as a workflow summary;
5. fail only when protocol/runtime paths changed, not for board-only or skill-only commits;
6. do not open duplicate issues automatically;
7. never fetch or print credentials.

This is a warning system, not an automatic submodule updater.

## Complete verification matrix

### Local/static

- `git diff --check`
- `./Tools/run-protocol-smoke.sh`
- all unit tests
- Release build for generic iOS device
- archived Info.plist has the intended version/build and `ITSAppUsesNonExemptEncryption = false`
- no SDK token, pairing record, API key, archive or IPA in Git

### Simulator

- launch and basic navigation
- setup copy and permission rows
- unit tests, including independent Noise envelope vectors

Simulator success does not validate CoreBluetooth peripheral advertising.

### Physical iPad 6

- clean pairing as described above
- relaunch reconnect
- one text message and Muse reply
- one `device.health` or harmless native command invocation
- remove pairing in Muse and verify Pal Again reports it
- pair again after removal
- deny one permission and verify only its corresponding feature fails
- allow all permissions and verify the setup guidance is accurate
- if the account exposes calls: voice-call connect, first sentence, hangup and chat record

### Network/runtime

- control stream is service 6 and `/api/gadget/control`
- chat remains service 0
- token refresh and reconnect preserve pairing
- Gadget API name lookup failure does not disconnect
- 502 uses backoff and does not clear credentials

## Release procedure for the next version

1. Commit and push the public source before starting a release build.
2. Build only through the existing Xcode Cloud workflow **Release to App Store**.
3. Do not locally archive/upload a release build.
4. Verify the Xcode Cloud run and build are visible in the owner's App Store Connect UI.
5. Add TestFlight What to Test and submit Beta App Review.
6. Create the matching App Store version and attach the same validated build.
7. For future releases choose `releaseType = AFTER_APPROVAL`, as requested by the owner.
8. Submit App Review only after metadata, screenshots, privacy, encryption and review notes are verified.
9. Confirm both TestFlight and App Store states through API and the visible UI.

## Suggested commit sequence

1. `Route the control stream through the Gadget API`
2. `Restrict pairing to official Muse servers`
3. `Read the Muse name from the Gadget API`
4. `Test the complete pairing advertisement`
5. `Document and monitor upstream SDK drift`
6. Separate gitlink-only commit if the SDK pin is advanced

Keep each step independently reviewable and tested.

## Definition of done for 2.0.3

- No production reference to `/link-control`.
- Control traffic uses service 6; daemon requests still use service 0.
- Unknown provisioning hosts cannot be committed.
- Existing valid pairings survive the update.
- `/api/gadget/me` is best-effort only.
- Advertisement regression tests cover the service UUID and firmware value.
- Clean pairing, chat and reconnect pass on the iPad 6.
- Public GitHub source matches the TestFlight/App Store build.
- Xcode Cloud produced the release.
- TestFlight and App Store submissions use the same marketing version.
- Automatic App Store release after approval is selected for the next release.

## Upstream references

- Control stream Gadget API: <https://github.com/facebookincubator/muse-gadget-sdk/pull/515>
- ESP32 server allowlist: <https://github.com/facebookincubator/muse-gadget-sdk/pull/505>
- Linux server allowlist: <https://github.com/facebookincubator/muse-gadget-sdk/pull/507>
- BLE protocol: <https://github.com/facebookincubator/muse-gadget-sdk/pull/523>
- Portable setup/session libraries: <https://github.com/facebookincubator/muse-gadget-sdk/pull/524>
- ESP32 BLE gadget: <https://github.com/facebookincubator/muse-gadget-sdk/pull/525>
- Live calls over BLE: <https://github.com/facebookincubator/muse-gadget-sdk/pull/526>
- iOS/Android BLE test apps: <https://github.com/facebookincubator/muse-gadget-sdk/pull/528>
- BLE follow-ups: <https://github.com/facebookincubator/muse-gadget-sdk/pull/537>
- Noise 502 report: <https://github.com/facebookincubator/muse-gadget-sdk/issues/529>
- Silent live-call downlink: <https://github.com/facebookincubator/muse-gadget-sdk/issues/508>
- Missing live-call turn: <https://github.com/facebookincubator/muse-gadget-sdk/issues/512>

