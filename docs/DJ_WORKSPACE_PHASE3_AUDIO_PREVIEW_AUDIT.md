# DJ Workspace Phase 3 — Transition Studio Audio Preview Audit

Base: `Resonate-True-Apk`
Working branch: `phase3/transition-studio-audio-preview`
Reference: Resonate DJ Workspace — Full Product and Technical Map, Phase 3 and acceptance criteria.

## Baseline findings

The current implementation is a useful native preview foundation, not a completed Phase 3.

### Already present

- Transition Studio selects two real library `Song` records and resolves each to a Media3-supported source URI.
- The native playback service owns isolated outgoing and incoming ExoPlayer preview decks with separate DSP sink identities. The canonical queue remains separate.
- Preview supports three modes: outgoing-only, incoming-only, and combined transition.
- Both decks are prepared before the shared blend ramp starts. The preview uses a monotonic elapsed-realtime clock for its gain envelope.
- Preview SFX can be loaded from the verified catalogue and scheduled against the transition.
- Automatic DJ SFX now waits for the verified sample to be accepted by the playback backend before engagement completes; selection, intentional policy skips, unsupported backends, and playback failures are distinguished in rack state and transition diagnostics. Delayed cues are capped early enough to leave a 1.2-second startup/audibility window before transition promotion.
- Preview cancellation uses generation fencing; the screen stops an owned preview on route disposal and on cue/track/setting changes.
- Candidate rows can be selected and re-run as alternative auditions.
- Cue positions can be adjusted before preview using source timelines and cue sliders.

### Remaining Phase 3 gaps

1. **Transition processing parity:** only `breakdownDrop` has a dedicated strategy-specific preview envelope. Other strategies use a disclosed reference crossfade fallback. The disclosure is correct and must remain; do not label fallback processing as the selected strategy.
2. **Mix Editor handoff:** an approved candidate now creates and persists a canonical two-occurrence `MixProject` with a `MixProjectTransition`, then opens `DjManualMixScreen`. Exact outgoing/incoming source cues, duration, kind, score/confidence, risk evidence, and preview fallback disclosure are retained. Existing project revisions are not overwritten because this handoff creates a new editable project. Device verification of the saved project and its rendered result remains outstanding.
3. **Source and failure verification:** native asynchronous source/decoder errors, SFX decode errors, synchronous prepare failures, and the 12-second prepare timeout now retain session-scoped failure telemetry after deck cleanup; the Transition Studio preview panel explains source access and prepare failures. A Dart parser regression test covers the failure telemetry contract. Runtime tests now cover cancellation/teardown queued behind an in-flight prepare, rapid pair replacement without overlapping native starts, runtime disposal stopping active preview decks, and disposal racing an in-flight preview start (cleanup waits for preparation, then stops the newly active decks). Native player errors from unavailable or revoked sources flow through session-scoped failure telemetry, and native teardown removes listeners, cancels timeout/ramp/SFX callbacks, clears both preview players, suspends DSP handles, and restores preview duck gain. Automatic DJ SFX now awaits verified sample playback acceptance, reports whether selection was skipped by policy or failed at the playback boundary, and reserves a minimum lead window for delayed cues. The current auxiliary player still reports acceptance before asynchronous decoder readiness; device/logcat verification is required to prove audible output and inspect any post-acceptance decoder failure. Direct Android instrumentation tests for permission revocation and cancellation during native preparation remain outstanding. Native output-device add/remove callbacks now stop any active isolated preview and release its preview DSP handles when output-route topology changes; canonical queue playback is not stopped. Device-level lifecycle and A/B listening checks remain outstanding.
4. **Phase 3.2 device verification:** verify cleanup on close, navigation, track replacement, route interruption, and app lifecycle changes on device.

## Implementation order

### 3.1 — Preview session contract and transport

- Extend `PlaybackTransitionPreviewBackend` with explicit pause, resume, and source-position seek operations.
- Implement native operations against the isolated preview players only; never seek or pause the canonical MediaSession decks.
- Fence every command by preview generation and deck identity, reject invalid positions, and report when a deck is no longer prepared.
- Keep SFX timing deterministic on pause/resume/seek; either rebase the SFX and blend clocks correctly or explicitly stop/restart the audition. Do not leave a partially active SFX tail.
- Add native policy tests and Dart backend contract tests before UI wiring.

### 3.2 — User-facing audition controls

- [x] Add play/pause/resume/stop and a source-position control to the preview surface.
- [x] Publish live native preview clock, deck positions, mode, strategy, and running/paused state through the Media3 state event stream.
- [x] Show outgoing and incoming source positions by combining native clipped-deck positions with each track's source cue offset.
- [x] Keep the shared seek clip-relative so both decks remain phase-aligned; native transport rejects invalid or stale sessions.
- [x] Stop the isolated audition when the Transition Studio app lifecycle becomes inactive, paused, or detached; generation fencing prevents a pending SFX load from starting native preparation after lifecycle cancellation and stops any native prepare already in flight.
- [ ] Verify cleanup on close, navigation, track replacement, route interruption, and app lifecycle changes on device.

- Add play/pause/resume/stop and a source-position control to the preview surface.
- Show the two source positions and shared transition progress from native preview state, not a fabricated waveform or UI timer.
- Disable controls when the native session is not prepared and report source/decoder errors explicitly.
- Verify cleanup on close, navigation, track replacement, route interruption, and app lifecycle changes.

### 3.3 — A/B transition comparisons

- [x] Preserve the selected track pair and assign two distinct accepted candidate configurations to A/B slots.
- [x] Show each candidate's source cues, duration, and exact processing/fallback disclosure.
- [x] Audition either slot through the isolated preview decks; switching candidates stops the previous preview before preparing the next.
- [x] Select either candidate to apply its kind, cues, and duration to the active pair settings.
- [ ] Verify audible A/B switching and repeated audition behavior on device.

### 3.4 — Mix Editor transfer

- [x] Transfer the approved candidate into a canonical editable project, not merely the DJ pair-preset store.
- [x] Create distinct outgoing/incoming track occurrence identities and preserve their exact source cue windows.
- [x] Persist the transition kind, duration, candidate score/confidence, risk evidence, and preview fallback disclosure in transition metadata.
- [x] Validate that both source windows contain the complete transition before creating the project.
- [x] Persist through `MixProjectRepository` before opening `DjManualMixScreen`, so the editor uses its normal revision-safe save path.
- [ ] Verify the saved project and rendered transition on device; renderer strategy parity remains a later-phase requirement.

## Acceptance and regression gates

Phase 3 is not complete until:

- Two actual local library tracks can be loaded and heard together through isolated preview decks.
- The user can seek source positions and operate preview transport without changing canonical playback.
- Outgoing-only, incoming-only, and combined modes behave correctly.
- The actual processing mode is disclosed accurately; unsupported strategy instructions are never implied to have executed.
- Two alternatives can be auditioned and compared on the same pair.
- An approved transition can be transferred into a saved Mix Editor project with the exact pair and timing preserved. (Implementation and unit coverage added; device/render verification remains outstanding.)
- Missing sources, invalid cues, prepare failures, rapid pair changes, route changes, backgrounding, and screen disposal leave no orphaned preview players or DSP handles.
- Tests cover the actual command and state contracts, not only UI labels or source-string presence.

## Guardrails

- Keep `Resonate-True-Apk` as the only source-of-truth base.
- Do not replace the isolated Media3 preview decks with canonical queue playback.
- Do not silently downgrade a requested transition technique; expose a named fallback.
- Do not claim preview/export parity until the same supported instructions are demonstrably executed by both.
- Keep DJ Console and DJ Library separate from DJ Workspace responsibilities.
