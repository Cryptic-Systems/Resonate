# DJ Scratch Release Renderer Safety

## Release-output barrier

The independent PCM release renderer is a candidate handoff endpoint, not an active
production output path. It must not be connected to the deck until the Media3
scratch cursor, audible clock, and release handoff are integrated.

Opening the renderer requires an explicit `media3OutputSilenced` confirmation.
A false value rejects the open before an AudioTrack is created. The caller must
establish that the canonical Media3 output for the same deck has been silenced
as part of the release protocol; merely reaching a cursor timestamp or observing
post-seek PCM is not sufficient.

After the barrier is satisfied, the renderer still requires:
- the exact Media3 AudioSession ID;
- the exact current routed output device and unchanged route generation;
- matching PCM16 sample rate and channel count;
- the expected post-DSP processing-chain identity;
- route revalidation before and during every output write;
- the effective deck gain, applied only after route validation.

## One-shot transfer coordinator

`DjScratchReleaseTransferCoordinator` owns the control-plane sequence for a
sealed tail: validate the exact capture and renderer contracts, require the
Media3-silence barrier, claim ownership once, open the renderer, drain the tail,
wait for the hardware playback head, and mark ownership drained. It rejects
mismatched media, generation, route, session, format, chain, timestamp state,
or non-direct scratch buffers before opening output.

Any open, render, accounting, or hardware-drain failure closes the renderer and
aborts the ownership generation. A successful transfer is terminal and cannot
be claimed a second time. Unit tests cover successful one-shot transfer,
Media3-silence rejection, route mismatch, and hardware-drain failure.

## Current implementation boundary

The Media3 service contains the capture-to-renderer release lifecycle state
machine and its route/session validation. This is protocol groundwork, not yet
a complete production-wired audible handoff. The remaining integration work is
documented below: preserving the sealed tail across Media3 flush, issuing the
cursor-derived one-shot seek from the correct control boundary, and proving
aligned post-seek PCM before any return crossfade.

The typed Flutter backend, runtime, provider session, and MusicProvider expose
the native platter-control and release commands. The jog-wheel widget now uses
the deterministic signed-velocity gesture mapper for its preview cursor, including
angle-wrap handling, timestamp validation, spike rejection, and track-boundary
clamping. A single release still commits the preview as one bounded Media3 seek.
A latest-value-wins command coalescer is available for a future native live-control
connection, but the widget does not yet publish high-frequency commands to the
native scratch path. This separation is deliberate: the native control method
still fails closed, and capture/release orchestration alone does not produce
audible scratching. The native scratch-rendering feature gate
(ENABLE_DJ_SCRATCH_AUDIO) remains closed. The timestamped PCM renderer must
be enabled only after its live bidirectional cursor is integrated and validated
on physical devices for latency, reverse audio, crackle, underruns, route
changes, transport preemption, and release continuity.


## Jog-console command integration

The physical jog gesture now queries the native readiness handshake before arming PCM-tail capture. A ready result is scoped to the current deck/media identity and gesture token; capture must complete before the coalesced live-control lane is opened. Signed velocity/cursor samples use the single-flight latest-value-wins lane. Release replaces pending movement, waits for the lane's idle barrier, sends the native inactive control, transfers the sealed tail, and requests the native seek/alignment handoff. Pointer cancellation, pause, deck promotion, track replacement, stale preparation, command failure, and widget disposal invalidate the lane and invoke the native abort endpoint. If readiness is false (as it remains while `ENABLE_DJ_SCRATCH_AUDIO` is closed), the console retains its existing single bounded Media3 seek on release. The feature gate is intentionally unchanged; this wiring is not evidence of audible scratch readiness or physical-device validation.


## Isolated device-validation build (2026-11-30)

The `scratchTestDebug` Android variant is the only build allowed to enable
live bidirectional PCM rendering and the native scratch command gate. It uses
the `.scratchtest` application ID suffix, displays as **Resonate Scratch Test**,
and is built/uploaded as a separate CI artifact. The `production` flavor sets
`ENABLE_DJ_SCRATCH_TESTING=false`; additionally, both native gates require
`BuildConfig.DEBUG`, so even a scratch-test release build remains disabled.
The production release APK continues to be built from the production flavor.

The debug test flavor does not bypass runtime safety checks: it still requires
the exact active deck/media identity, dual-deck mode, stable actual AudioTrack
route and session, supported PCM16 format, valid timestamp history, and the
existing capture/renderer/seek/alignment handoff. Route changes, interruptions,
invalid timestamps, underruns and failed handoffs must abort rather than leave
two competing audible outputs. The build gate makes the path testable; it does
not claim physical-device validation has passed.


## Continuous PCM renderer integration — current development stage

The timestamp processor now has a concrete continuous PCM16 render stage. Each
physical deck owns a bounded four-second history ring. Timestamp-ledger PTS
associates source PCM frames with media time; the audio thread samples one
immutable mailbox snapshot per block and reads the ring using a fractional frame
cursor. Signed cursor velocity supports forward, reverse, and zero-velocity
platter hold. Interpolation rejects missing frames and timestamp discontinuities.
The input buffer is consumed only after a complete replacement block is rendered;
otherwise the processor preserves the original input block and records a render
fallback.

### Release behaviour corrected

A pointer-up command no longer blends scratch PCM with the current Media3 input.
That blend was unsafe because decoder input can be ahead of the audible scratch
cursor. On release, the renderer now holds the buffered PCM timeline and advances
it at 1x while the control plane seals/transfers the release tail and performs
catch-up. The held renderer is retired only by an explicit mailbox generation
reset/flush or transport invalidation. If retained history cannot satisfy a full
output block, the render fails closed and the handoff must abort; it must not
pretend the live decoder block is aligned.

The updated render-policy tests cover forward, reverse and held platter motion,
cursor time, multi-block release hold, and a decoder-ahead input block that must
not leak into the output during release. This is a unit-tested audio-thread
rendering stage, not proof that the entire release protocol is complete.

### Gate and remaining integration work

`ENABLE_DJ_SCRATCH_TESTING` remains **false** in the standard APK on
`resonate-voice-audit`. The protected production branch remains untouched.
Do not distribute an enabled APK yet.

Still required before opening the gate:

1. Wire continuous signed platter updates to this processor and prove the
   command lane's identity, generation, and audio-thread ordering under stress.
2. Seal the post-DSP release tail before any Media3 seek/flush and retain its
   ownership independently of processor flush.
3. Issue exactly one catch-up seek to the frozen PCM cursor media time from the
   main/control thread, not from `queueInput`.
4. Observe fresh post-seek source PCM and require PTS alignment with the frozen
   cursor; independently verify the audible sink clock.
5. Transfer the sealed tail through the exact AudioTrack route/session/format/
   processing-chain contract, then wait for hardware drain.
6. Crossfade only after the tail is drained and Media3's output is aligned.
7. Validate reverse audio, platter hold, release continuity, latency, underruns,
   route changes, interruption, pause, track replacement, and A/B promotion on
   physical Android hardware.

A successful build or isolated renderer test is not permission to open the
feature gate. Engineering integration and physical-device validation are
separate release criteria.
