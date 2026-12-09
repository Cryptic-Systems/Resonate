# DJ Scratch PCM and Release-Handoff Safety

## Build gate

This working branch enables the real decoded-PCM platter path in both build types so it can be validated in a normal, non-debug APK:

- **Debug APK:** `ENABLE_DJ_SCRATCH_TESTING=true`.
- **Release candidate APK:** `ENABLE_DJ_SCRATCH_TESTING=true`.

This is a release-candidate validation build, not authorization to merge or publish the feature. The PR remains separate from the production base while physical-device checks are pending. The service-local `ENABLE_DJ_SCRATCH_AUDIO` flag aliases this BuildConfig field. CI must verify that the release variant contains `true`; only a physical device can establish audible continuity and route/lifecycle behavior.

## Live decoded-PCM scratch path

The manual DJ Console does not play a prerecorded scratch sample. After the readiness handshake succeeds, the gesture starts a bounded post-DSP release-tail capture and opens the latest-value-wins command lane for that exact physical deck and media identity.

The Media3 timestamp processor:
- associates decoded PCM blocks with source-media PTS;
- maintains a bounded four-second PCM16 history per physical deck;
- consumes one immutable platter-control snapshot per audio block;
- renders forward, reverse and held cursor motion from the timestamped PCM history;
- interpolates fractional frame positions and rejects gaps/discontinuities;
- passes normal playback through unchanged when scratch is inactive;
- crossfades once from the last valid scratch sample to the advancing Media3 decoder PCM if an established scratch cursor loses valid history, then remains in decoder pass-through until the gesture generation is retired. This recovery avoids a latched-silence failure; it is not a successful scratch render and may produce a cursor discontinuity.

The scratch renderer runs before the main native DSP stage, so the rendered platter audio continues through Resonate's normal processing chain. Release-tail capture is downstream of DSP and captures the actual processed PCM needed for the handoff.

## Release-output barrier

The independent PCM release renderer is used only as part of the one-shot release handoff. It must never play concurrently with the canonical Media3 output for the same deck.

Opening it requires an explicit `media3OutputSilenced` confirmation. A false value rejects the open before an AudioTrack is created. After the barrier is satisfied, the renderer still requires:
- the exact Media3 AudioSession ID;
- the exact current routed output device and unchanged route generation;
- matching PCM16 sample rate and channel count;
- the expected post-DSP processing-chain identity;
- route revalidation before and during every output write;
- the effective deck gain, applied only after route validation.

## One-shot transfer coordinator

`DjScratchReleaseTransferCoordinator` owns the control-plane sequence for a sealed tail: validate the exact capture and renderer contracts, require the Media3-silence barrier, claim ownership once, open the renderer, drain the tail, wait for the hardware playback head, and mark ownership drained.

It rejects mismatched media, generation, route, session, format, chain, timestamp state, or non-direct scratch buffers before opening output. Any open, render, accounting, or hardware-drain failure closes the renderer and aborts the ownership generation. A successful transfer is terminal and cannot be claimed a second time.

## Jog-console lifecycle

The physical jog gesture:
1. checks readiness for the current deck/media occurrence and actual AudioTrack route;
2. begins bounded release-tail capture;
3. opens the coalesced live-control lane and sends signed velocity/cursor updates;
4. replaces pending motion with the release command and waits for the lane's idle barrier;
5. disables active platter control, transfers the sealed tail, and requests the cursor-derived catch-up seek;
6. waits for fresh post-seek PCM and audible-clock alignment before the return ramp completes.

Pointer cancellation, pause, deck promotion, track replacement, stale preparation, command failure, route change, and widget disposal invalidate the lane and abort the matching native release generation. If readiness is false, the Console retains its existing single bounded Media3 seek on release. The fallback is not presented as audible scratching.

## Current validation boundary

The continuous PCM render policy, timestamp ring, command coalescer, release-tail lifecycle, route/session contract, transfer coordinator, and identity-bound release commands have automated tests. These tests establish deterministic policy and protocol behavior, not audible performance on a physical Android device.

Before merging or publishing scratch as a production feature, validate on physical hardware:
- forward, reverse and zero-velocity platter hold;
- latency and response under sustained gesture input;
- no crackle, underruns, clicks, or decoder-ahead leakage;
- release continuity and exact cursor catch-up;
- route changes and Bluetooth/headphone handoff;
- pause, interruption, transport preemption, track replacement and A/B promotion;
- repeated gestures and cleanup after failed/aborted transfers.

Do not treat CI or an isolated renderer test as proof of audible safety. This branch deliberately creates a release candidate for physical testing; production merge/publication still requires successful device validation and explicit approval.

## Historical build-gate experiment

A separate-flavor approach was briefly implemented and then removed at the user's request. It is not the current build strategy. The current strategy is debug-enabled / release-disabled as described above.
