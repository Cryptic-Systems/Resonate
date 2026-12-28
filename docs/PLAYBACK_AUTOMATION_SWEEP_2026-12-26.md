# Playback automation audit — 2026-12-26

Base: Resonate-True-Apk. Scope: user-reported pause/resume fade, focus response levels and DSP shortcut. This is a source audit, not device verification.

## Changes in this PR
- User pause/resume transport now uses a cancellable short Media3 master gain ramp; system and noisy pauses remain immediate. The DSP settings shortcut is removed from Playback automation only.
- Verify actual audible behavior on device; CI alone cannot validate sound. Test rapid pause/play, pause then next/stop, crossfade and sleep fade, and notification/headset controls. Verify gain returns to unity after cancellation and no stale command starts playback. The ramp currently uses master gain, so check interaction with any other master-volume writers and native external transport commands.

## Focus findings — not fixed by the fade change
- The UI describes levels 1/2 as manual resume after full loss, 3 as 30 seconds and 4 as 3 minutes. A two-minute call resuming after it ends is consistent with Level 4's advertised window. Longer calls have not been tested by the user.
- AudioFocusSettings and FocusInterruptionRuntime define policy/state, but the inspected provider paths do not connect these to native focus events. Media3/ExoPlayer is the focus owner and may automatically resume on focus gain. Do not assume the UI's level-specific thresholds are enforced. The provider's _resumeAfterSystemFocus and duck/unduck helpers appear unused; focusLostAt is not a reliable native focus-loss timestamp. Confirm with integration tests before declaring levels functional.
- The pure Dart policy model now expresses the UI's distinct windows: Level 3 is capped at 30 seconds, Level 4 at three minutes, and Levels 1/2 or disabled automation never auto-resume after a recorded loss. Boundary tests cover both limits. This is a policy-model correction only: no inspected provider path consumes `AudioFocusSettings.mayAutoResume` or `FocusInterruptionRuntime.mayAutoResume`, so native ExoPlayer can still act independently. Level 1/2's manual-resume guarantee is not yet enforced by the native focus manager.
- Native communication-mode checks block playback while a call is active, but a check alone cannot enforce post-call duration or user intent. The Dart communication query now fails closed on null/error responses. Track starts, completion auto-advance and silent-playback recovery now use the same guarded focus-claim path; session preparation itself leaves focus handling disabled. Native guard coverage and OEM/VoIP behavior still require device verification.
- Silent-playback recovery previously had its own focus-enable path. It now routes through the guarded focus-claim path, but it still needs to respect the future explicit focus-loss/resume prohibition, including when the app returns to foreground.
- The settings switch says manual mode disables automatic ducking/resume, but native focus handling is independent of that setting. Level 1/2 duck gain and the unused focus helpers need end-to-end verification against actual native focus behavior.

## Required follow-up
Keep one native focus owner. Expose loss/gain events with monotonic timestamps and reason, track whether playback was active before loss, and gate automatic resume on automation enabled, level, duration, current user intent, and communication state. Avoid treating all focus losses as calls. Ensure manual pause/stop, noisy output and permanent loss invalidate pending resumes. Define behavior for transient duck vs full loss and preserve sleep/leveling gains. Prevent speculative recovery from bypassing the gate. Verify Android's automatic focus behavior cannot independently restart playback against policy.

## Device matrix
Test each level and automation off with notification duck, short call, 30s boundary, 2-minute call, 3-minute boundary and longer call; another music app taking focus; user pause during call; headset disconnect; screen off/background and foreground; crossfade and sleep timer. Record whether playback is silent during the call and whether it resumes after focus returns. No long-call result is assumed.
