# Playback stability audit — 2026-12-01

Branch: `resonate-voice-audit`

This audit separates confirmed code defects from observations that still need a fresh device report. The available diagnostics export is dated 2026-11-29; it does not contain a captured crash record or crash stack, so it cannot establish the cause of the more recent intermittent Android force-close.

## Confirmed fixes

### DJ transition SFX restoration during Media3 handoff

The diagnostics export contained seven occurrences of:

`DJ transition SFX restore: Bad state: Legacy just_audio engines are unavailable while Media3 owns or is preparing playback.`

The restore path selected a Media3 session only after `_media3ProviderSessionActive` became true. During the prepared handoff window, that left the session null and allowed the rack to evaluate legacy EQ getters even though the legacy EnginePair was unavailable.

The DJ SFX engage, tick, and restore paths now resolve the injected Media3 session first, including during the prepared handoff. Legacy EQ getters are used only when there is no Media3 or overlay session.

### Repeated seek dispatch

The same diagnostics export recorded 242 seek commands, with 59 arriving less than 500 ms apart. `PlaybackCoordinator.runTransport` intentionally did not serialize transport commands, so repeated seeks could dispatch overlapping native player mutations.

A dedicated single-flight `runSeek` lane now serializes native seek operations. The existing playback-intent token check runs inside the lane, so queued seeks that have been superseded return without issuing another native seek. An already-dispatched native seek is allowed to finish. Tests cover serialization and recovery after a failed seek.

### MediaSession reattachment after Activity task removal

The Android manifest intentionally leaves `.media.Media3PlaybackService` independent of the Activity task. This allows background audio to continue when the user swipes Resonate away from Recents. The previous Flutter startup path always loaded the persisted queue into Media3 and could then seek to the last persisted position, even if the existing native MediaSession was still playing the same track.

The startup path now checks the connected native queue identity. If its current media ID still exists in the restored Resonate queue, it reconciles the queue in place through Media3's playlist synchronization operation. That operation preserves the current MediaItem/player and its live position when the occurrence survives. A saved resume position is applied only when no matching native item survives. A regression test covers reattachment without a queue reload or seek.

This protects the expected service-outlives-Activity lifecycle in code; verify it on a physical device by swiping the Activity away during playback, relaunching, and confirming that the same track, position, queue and play state remain visible without an audible restart.

### Queue completion recovery and transition evidence

The Media3 end-of-track watchdog now distinguishes ordinary completion from a transition that has stopped progressing. For a stalled crossfade/preload, it checks native media identity first, revokes the stale transition generation, cancels the native fade, restores transition cleanup state, and re-enters the canonical completion handler. Late transition continuations cannot promote a stale track or advance the queue a second time. A regression test leaves the native crossfade Future unresolved while the outgoing item completes and verifies one queue advance.

The Media3 transition path now records a consistent lifecycle in addition to its existing detailed events:

- `completion_detected`: completed item, queue index/length, upcoming IDs, repeat mode, transport epoch, native deck/media/position/play state and transition flags
- `transition_requested`: outgoing/incoming occurrence IDs and queue positions, upcoming queue IDs, repeat mode and native transition status
- `transition_started`: generation/transport ownership, deck identity, duration, remaining time and prepared start position
- `transition_committed`: confirmed promoted item, resulting queue position, playback state and generation
- `transition_failed`: stage (including preload), error, native active item/position, queue and generation state
- `transition_recovered`: whether native promotion had already happened or stalled completion recovery reclaimed ownership

These are checkpoints for diagnosis, not proof that every transition outcome has been exercised on hardware. They preserve the distinction between a failed fade before promotion (where the outgoing deck remains authoritative) and an error after native promotion (where reconciliation must retain the incoming deck).


## Observations requiring fresh device evidence

- **Android process termination:** the user clarified that Resonate is not reporting an in-process crash; Android is terminating the app process. In-app diagnostics cannot reliably capture an external process kill or its system-level reason. Do not spend time expanding crash logging for this symptom. When it happens again, the user will capture an Android system bug report promptly so ActivityManager, low-memory-killer, ANR, and media-service lifecycle evidence can be examined.
- **Audio underruns:** two underrun events were recorded on the active deck while Media3 reported no buffering. The native callback now snapshots the affected physical deck's media ID, position, buffered position, playback state, playing intent, speed, AudioTrack session, route device/sample rate/channel count, and whether it was active at the time. This improves diagnosis of future audio underruns without claiming the two historical events are fixed.
- **Crossfade gain warnings:** four warnings occurred with `crossfadeStatus=completed` and `crossfadeProgress=1.0`. The prior detector compared logical active/standby volumes across a physical deck-role promotion, creating false positives. It now compares A-to-A and B-to-B physical deck output volumes only when the AudioTrack session identity is unchanged. A real same-session physical gain jump remains reportable; a role swap alone is ignored.
- **Recents/task removal:** removing the Activity task does not necessarily stop the foreground Media3 media-session service. Playback continuing while the launcher starts a fresh Activity is expected Android media-service behaviour. The Activity must reconnect to the existing session and restore the visible queue/track state; verify that separately from process-termination stability.
- **Queue completion:** repository issue #5 describes completion during a crossfade leaving upcoming tracks unplayed. The stalled-transition recovery and exactly-once regression test are now in place. The historical diagnostics export did not reproduce the stop-with-upcoming-items event, so the fix is regression-hardened but still needs physical-device confirmation.

## Scratch status

Manual scratch development is paused at the user's request. The standard APK build gate remains `ENABLE_DJ_SCRATCH_TESTING=false`. The recent scratch-related changes were limited to Kotlin package imports required for compilation and correcting a stale test fixture expectation; no scratch feature gate was opened and no scratch-enabled APK is intended for device testing.

Resume scratch engineering only after the broader playback stability work has been reviewed and the user asks to restart it.
