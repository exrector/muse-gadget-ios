# Modern chat media and approval status (issue #11)

Report: [GitHub issue #11](https://github.com/exrector/muse-gadget-ios/issues/11).
Reported environment: iPhone 8, iOS 16.7.16, Pal Again 2.2 (exact build unspecified).

## Findings

The same failure paths exist at tag `v2.2-b31-unsigned` and the current main
base. `display.draw_file` stores an image in the shared model and returns
`drawn: true`, but the Modern stage and chat did not render that value.
The Modern transcript also parsed sandbox attachments and retained only the
text; image-only messages could become empty, and audio/document links lost
their file affordance. Classic used the same parser but rendered the
attachment cards.

Modern intentionally remains a video-call-first interface. Its lightweight
chat is for reading, copying, sending text and reviewing media. Voice note
recording remains a Classic feature by design (maintainer decision
2026-12-31), distinct from microphone mute and the live call.

## Changes

- The existing Modern chat control indicates pinned content or recent chat
  attachments. A thumbnail in the chat header opens a local image viewer
  above the stage. Closing the viewer preserves the pin; the unpin button
  removes it. The live video/audio session remains mounted; nothing is
  displayed automatically over a call.
- Modern retains assistant-provided sandbox file attachments while preserving
  user text for copying. It renders the existing shared attachment cards,
  including compact image thumbnails, and the same QuickLook preview used by
  Classic. Downloads, file limits and path validation are unchanged.
- A server approval is not the same as a local `MuseApprovalCenter` prompt.
  The public SDK's voice workflow does not expose a server approval-card
  decision API ([SDK voice guidance](https://github.com/meta/muse-gadget-sdk/blob/61fa0f101b6900e0d3a1df28435092bfd781a34c/esp32/AGENTS.md#L1025-L1035)).
  The `agent.status: needs_approval` event has no action-specific approval
  token; since 17e1e2c it is shown during an active call. The chat now shows
  a localized notice to handle the request in Muse when not in a call, and
  the Modern HUD indicates that approval is needed. No fake approval
  button, automatic replay or new permission is added. Existing local
  Allow/Deny alerts stay intact.
- All eleven shipped app languages include the new strings, using APIs
  supported by the existing iOS 15 minimum.

## Verification

Static analysis of the tagged 2.2 source and current main; simulator coverage
includes image-only sandbox markup, audio/document links, verbatim user text,
peer photo placeholders and streaming transcript scrolling. A dedicated
small-screen simulator test opens a cached fixture in the Modern QuickLook
sheet without a live server or user data.

Physical reproduction on the reporter's iOS 16.7.16 device remains pending;
the report did not identify the action that required approval, so a possible
local-alert issue cannot be ruled out without that detail. No claim is made
that a server text request can be transferred to a separate call.

Results (2026-12-31):

- 325/325 tests passed on a newly created iPhone SE (3rd generation)
  simulator, iOS 18.6, with the same 375 × 667-point screen class as iPhone 8.
  The cached-attachment test confirmed a real native preview presentation.
- The four focused Modern tests also passed on the existing SE simulator.
  Its full run had one unrelated legacy pinned-timer assertion with an old
  saved card; the clean simulator run passed that assertion without changing
  its code or erasing the existing simulator.
- Protocol smoke passed (pairing V5, BLE framing, extension core, 17 public
  replies). All 11 localization files passed property-list lint.
- Signed generic iOS-device Debug build succeeded with the existing iOS 15
  deployment target. No physical device was updated; the experimental robot
  build and the user's uncommitted project/signing changes were left alone.

## Physical validation: iPhone 6s, iOS 15.8.8

The maintainer installed commit 030fd37 over the existing app via USB and
confirmed all three Classic baseline checks, then all three Modern checks
with the same files without retransmission: pinned indicator, thumbnail
and viewer, PNG/TXT/WAV opening. New content arriving directly in Modern
was also confirmed with a new pinned image and chat attachment. The
maintainer confirmed media visibility/accessibility and uninterrupted call
operation. This covers the media portion of issue #11 on a device older
than the reporter's iPhone 8; the reporter's exact iOS 16 build and original
server/local approval request remain unverified.

During this physical check a separate cosmetic issue appeared on iOS 15:
the green online outline at the edges of the Modern control rail did not
match its translucent background. The portrait and landscape rails now
share one measured circular rounded rectangle for material, tint and the
2-point inset stroke. The shape's radius is half the shorter measured side,
so the rounded ends do not depend on separate legacy Capsule calculations.
No control placement, call state or interaction is changed. The revised
visual appearance still needs a physical check on the 6s.

The geometry regression test passed for both 346 × 62 pt and 62 × 346 pt,
and a smaller 320 × 54 pt rail. Full iPhone simulator suite: 326/326 passed.
Signed iOS-device build succeeded; installed in place on the same iPhone 6s
via USB, without resetting its app data, ready for the visual recheck.

Final maintainer visual recheck after installing 05dd1be (18:44 MSK,
31 December): the revised control-rail outline was confirmed OK following
the requested portrait and landscape check on iPhone 6s. The media and
cosmetic fixes are ready for integration. Remaining issue #11 follow-up:
ask the reporter what precise action requested approval (server vs
local), and invite confirmation on their iPhone 8/iOS 16.7.16. Voice
memo capture remains intentionally Classic-only.
