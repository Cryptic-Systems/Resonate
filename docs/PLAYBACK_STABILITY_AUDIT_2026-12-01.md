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

## Observations requiring fresh device evidence

- **Android process termination:** the user clarified that Resonate is not reporting an in-process crash; Android is terminating the app process. In-app diagnostics cannot reliably capture an external process kill or its system-level reason. Do not spend time expanding crash logging for this symptom. When it happens again, the user will capture an Android system bug report promptly so ActivityManager, low-memory-killer, ANR, and media-service lifecycle evidence can be examined.
- **Audio underruns:** two underrun events were recorded on the active deck while Media3 reported no buffering. The native callback now snapshots the affected physical deck's media ID, position, buffered position, playback state, playing intent, speed, AudioTrack session, route device/sample rate/channel count, and whether it was active at the time. This improves diagnosis of future audio underruns without claiming the two historical events are fixed.
- **Crossfade gain warnings:** four warnings occurred with `crossfadeStatus=completed` and `crossfadeProgress=1.0`. The prior detector compared logical active/standby volumes across a physical deck-role promotion, creating false positives. It now compares A-to-A and B-to-B physical deck output volumes only when the AudioTrack session identity is unchanged. A real same-session physical gain jump remains reportable; a role swap alone is ignored.
- **Recents/task removal:** removing the Activity task does not necessarily stop the foreground Media3 media-session service. Playback continuing while the launcher starts a fresh Activity is expected Android media-service behaviour. The Activity must reconnect to the existing session and restore the visible queue/track state; verify that separately from process-termination stability.
- **Queue completion:** repository issue #5 describes completion during a crossfade leaving upcoming tracks unplayed. The current Media3 provider defers completion while a crossfade/preload owns advancement and drains the pending completion after the transition. The available diagnostics export did not reproduce a stop-with-upcoming-items event, so keep this under regression coverage rather than claiming a new reproduction.

## Scratch status

Manual scratch development is paused at the user's request. The standard APK build gate remains `ENABLE_DJ_SCRATCH_TESTING=false`. The recent scratch-related changes were limited to Kotlin package imports required for compilation and correcting a stale test fixture expectation; no scratch feature gate was opened and no scratch-enabled APK is intended for device testing.

Resume scratch engineering only after the broader playback stability work has been reviewed and the user asks to restart it.
