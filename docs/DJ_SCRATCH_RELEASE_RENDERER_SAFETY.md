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

The Media3 service now owns the capture-to-renderer release lifecycle. It
validates the actual AudioTrack route and session, captures the bounded
post-DSP tail, transfers it on a dedicated worker, silences Media3 through the
canonical gain policy, issues one catch-up seek, and waits for fresh source PCM,
the audible sink clock, and hardware playback-head drain before its 240 ms
return ramp. Route, media, transport, and service invalidations abort the
handoff and restore the prior deck gain.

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


## Standard APK validation on resonate-voice-audit (2026-11-30)

The separate `scratchTest` product flavor has been removed. On the
`resonate-voice-audit` development branch, the ordinary Android APK variant
sets `ENABLE_DJ_SCRATCH_TESTING=true`; the native DJ scratch command gate and
timestamped bidirectional PCM render gate therefore apply to the standard
debug and release APKs from this branch. CI builds and uploads the regular
`app-release.apk` only; there is no second scratch-specific APK or application
ID.

This is branch-scoped device testing, not production promotion. The protected
`Resonate-True-Apk` branch is unchanged and its scratch gate remains closed.
Runtime checks for exact deck/media identity, dual-deck eligibility, PCM16
format, valid timestamp history, resolved AudioTrack route/session and the
coordinated release-tail/seek/alignment lifecycle remain mandatory. CI success
confirms build and unit-test integrity; reverse-audio quality, latency, crackle,
underruns, route changes and interruption recovery still require physical-device
testing.
