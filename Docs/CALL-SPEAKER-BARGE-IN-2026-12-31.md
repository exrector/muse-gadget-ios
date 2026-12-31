# Speakerphone reply cutoffs (2026-12-31)

## Hardware observation

On iPhone 15 Pro Max, the user reported missing chunks of Muse speech while the server-rendered avatar's lips kept moving. The same user did not reproduce the issue with Bluetooth headphones. A 246-second video call at 100% built-in speaker volume used VoiceProcessingIO (`vp=1`, 48 kHz); the headphone call used Bluetooth HFP (`vp=0`, 24 kHz). The audio engine remained running.

| Call time | Buffered audible packets / microphone RMS | Incoming audio / video per 250 ms |
| --- | --- | --- |
| 72.253 s → 72.504 s | 23 → 0 / 52 → 1700 | 12 → 14 / 30 → 31 |
| 217.502 s → 217.753 s | 25 → 0 / 0 → 1987 | 12 → 12 / 32 → 33 |

The render callback continued, with no new underrun or route change at either transition. Subsequent audio was still arriving. This is consistent with the local playback fence being triggered, not an interrupted network connection. The old trace did not log interruption origin, so it cannot independently distinguish user speech from residual echo in every individual transition.

## Client behavior

Previously, the client called `interrupt()` after 8 consecutive loud 20 ms microphone packets in video calls (4 × 40 ms in voice-only calls). That emptied the audio ring and fenced the remainder of the reply. System echo cancellation does not guarantee that the residual microphone signal is human speech.

The changed policy separates the server's full-duplex input from local amplitude-based playback interruption. On built-in speaker/receiver, unknown/mixed routes or captured system audio, amplitude alone no longer flushes playback. Full-duplex input remains open when enabled; explicit interruption and server-side speech handling remain available. Headphone routes retain the local threshold. Route changes reevaluate the policy and reset the frame counter.

Audio routing, system voice processing, mute and half-duplex preferences are otherwise unchanged. Diagnostic events now distinguish manual and local voice interruption; profiler ticks record the local policy, fence and mic mute.

If the server still misinterprets residual speaker echo, disabling **Full duplex — interrupt by voice (Beta)** before a new call remains the existing half-duplex fallback. This is not evidence that server-side acoustic echo cancellation has been solved. Hardware A/B verification with real speech, silence and deliberate interruption is required.


## Candidate verification

- Four local interruption policy regression tests plus two input-gate tests
  passed on the iOS simulator.
- Signed Debug build succeeded and was installed in place on iPhone 15 Pro
  Max. Launch succeeded; no app data was removed.
- Actual post-change speakerphone and deliberate-interruption tests are still
  pending. Do not treat the simulator as an acoustic test.

## Physical follow-up on the candidate

The owner confirmed that the long monologue played through without
unrequested interruption, then intentionally spoke during a reply and Muse
responded to the new utterance. A subsequent read of the same completed
342.037-second video-call trace at 100% speaker volume confirmed:

- 1,367 profiler ticks, including 1,362 with the audio engine running and
  VoiceProcessingIO enabled; local amplitude interruption was disabled and
  the playback fence remained clear on every tick.
- 17 ticks of simultaneous speaking and microphone RMS >= 360. No manual
  or local-voice interruption event; no microphone mute event.
- At approximately 180.25 s and 270.26 s, audible audio was still arriving
  while microphone packets continued to be sent (10–15 per 250 ms). Incoming
  audio then fell to zero or quiet keepalive rate, the buffered speech drained,
  and video continued. The local fence was never raised. This agrees with
  the observed deliberate interruption being upstream behavior; the RTP
  trace does not expose Meta's internal cancellation reason.

Full duplex means simultaneous listening and speaking; cancellation of a
reply is a separate policy. The gadget no longer erases the reply merely
because its own loudspeaker is loud. It cannot restore future speech that
the server has stopped transmitting. This physical test supports the
speakerphone fix; it is not a claim that every future echo or network
condition is eliminated.

Full combined iOS simulator regression: 363 tests, 0 failures.
