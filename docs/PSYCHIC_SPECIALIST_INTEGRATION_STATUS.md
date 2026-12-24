# Psychic specialist integration status

**Status:** research/integration checkpoint  
**Resonate branch:** `integration/updated-psychic-resonate`  
**Base:** `Resonate-True-Apk`

This document distinguishes working integration adapters from trained or perceptually validated specialists. A successful build is an engineering gate, not evidence that an audio-character model is accurate.

## Current readiness

| Specialist | Resonate integration | Evidence level | Current limitation |
| --- | --- | --- | --- |
| Bass | Completed-track offline analysis exposes the existing BassCharacterIntelligence report. | Derived DSP measurements and deterministic classifier; CI verified. | Experimental character proxy, not human-validated perception or a deployable model. |
| Rhythm | Offline timestamped PCM-window diagnostics are exposed separately from the existing DJ profile. | Envelope/onset/periodicity proxies; synthetic unit tests and CI verified. | Not a beat tracker, BPM estimator, percussion/source classifier, or trained Rhythm specialist. |
| Tonal | Integrated as a bounded Android offline/background diagnostic in the existing Psychic analysis report. | Promoted 24-band Bark PSD and harmonic-comb estimators; channel-power averaged stereo PSD; per-window timestamps, sample rate, FFT/hop, window and normalization metadata. Native JNI executes on the existing analysis executor. Exact Resonate CI passed on `8d350087`. | Frame-local `dsp_proxy`, one centered frame per sampled window, at most eight windows per call. No track-level tonality or human-perceptual claim; other platforms return unavailable. |
| Spatial | Not production-integrated. | Research-only measurement and confound audits; M/S ratio scale-floor correction and gain-invariance tests are present on the Psychic research branch. A replicated matched false-movement audit shows stationary frequency-dependent panning and combined confounds can mimic movement cues. | No rights-cleared listening set or human annotations. Mixture/source attribution and perceptual movement remain unresolved; synthetic construction truth is not human gold. |

## Tonal integration and remaining validation

The Tonal measurement module is now vendored from Psychic into Resonate's existing DSP engine and compiled as part of `dsp_engine`. The Android MethodChannel route `psychicAnalyzeTonalWindows` validates bounded input and dispatches analysis to the existing background executor. The native bridge accepts up to eight independent decoded PCM windows, chooses one centered 8192-sample frame per sufficiently long window, and does not concatenate windows or infer continuity across gaps.

The report is frame-scoped and carries:
- 24 Bark-band partial spectral flatness, peak prominence, peak-energy concentration and peak frequency, with per-band support/status;
- bounded harmonic-comb evidence and explicit abstention status;
- sample rate, frame timestamps, FFT size, hop size, channel count, symmetric-Hann window identity and one-sided PSD normalization;
- channel-power averaging after independent per-channel transforms, preventing anti-phase waveform cancellation.

This is a diagnostic `dsp_proxy`, not a trained or human-validated Tonal perceptual model. It does not identify notes, keys, chords, melodies, instruments or perceived consonance. It does not alter EQ, limiter, gain, routing, playback or manual settings. If the platform, input, or analysis is unavailable, the existing analysis path fails open.

Remaining Tonal validation:
1. Exercise the new route on real Android devices with short, long, mono, stereo, anti-phase and low-level material; inspect frame timing and abstention.
2. Expand adversarial measurement coverage for close/off-bin/detuned/inharmonic partials, DC/Nyquist boundaries, low sample rates, multichannel input and PSD normalization.
3. Preserve per-window gaps and metadata; do not aggregate into track-level claims without a separately validated aggregation design.
4. Obtain rights-cleared representative recordings and independent human labels before making perceptual claims or training a model.

`8d350087212bf0511e62929ad809e30eb8646c21` passed Resonate CI run `51544986025`, including Flutter analysis/tests, native DSP tests, Android DSP tests, release/debug APK builds, package/signature checks and manifest audit. This verifies build/integration integrity, not device playback or perceptual accuracy.

## First physical-device observation

The user-installed Resonate build #6324 (PR workflow run `51547479152`, exact branch head `109651b6277f07aca8ad3b918e37265652e94d4b`) was reported to play without audible distortion during an initial listening session with the limiter manually OFF. The user described this as a promising first, not-yet-fully-wired build. This is a valuable single-device observation only; it does not establish route-wide, device-wide or programme-material-wide headroom safety, nor does it validate specialist accuracy. No limiter preference or DSP setting was changed in response.

Next device checks should separately record:
- sustained playback and track changes, including gapless/crossfade transitions;
- low-level and high-level material, dense transients and bass-heavy passages;
- limiter manually OFF and ON, verifying the preference remains stable across track changes and app restarts;
- speaker, wired output and Bluetooth routes where available;
- seek, pause/resume, background playback and analysis during playback;
- CPU/thermal behaviour, glitches, and analysis failure/fail-open behaviour.

Record the device model, Android version, output route and track characteristics with observations; do not upload or retain copyrighted audio.

## Spatial research gate

Spatial remains research-only. The current research branch has corrected the M/S ratio's absolute-floor scale dependency and added mono/near-mono common-gain invariance tests. Matched false-movement counterfactuals replicated across independent seeds show that frequency-dependent panning and combined stationary confounds can change temporal ILD without actual source movement. No movement classifier or perceptual model is promoted.

The blind listening protocol is now internally aligned to 30 rights-cleared excerpts, three independent reviewers per excerpt, six separate 0–3 dimensions, explicit uncertain/not-observable states, and six delayed repeat excerpts per reviewer. No recordings have been cleared, no reviewers recruited and no labels collected. Do not treat the protocol as completed validation.

## Cross-specialist boundary

The four specialists must retain independent payloads, schemas, provenance, confidence semantics and abstention states. Shared orchestration may collect results but must not average incompatible scores, manufacture consensus, or upgrade one specialist's proxy into another specialist's evidence.

## Playback and data safeguards

- Specialist analysis remains offline/background-only and consumes sampled PCM windows already produced by Resonate's analysis pipeline.
- No specialist worker, FFT planning, allocation, blocking, logging or model inference is added to the real-time playback callback.
- Analysis failure must remain fail-open and must not interrupt playback.
- Raw audio remains transient; do not commit recordings, stems or copyrighted samples.
- Manual EQ and limiter preferences remain authoritative. Specialist outputs are not control signals.
- No production dependency is added without review.

## Next engineering sequence

1. Complete physical-device testing of the current release/debug APKs and inspect the Tonal report for frame timing, anti-phase stereo, insufficient support and fail-open behaviour.
2. Add adversarial Tonal measurement tests before considering any broader specialist claim.
3. Keep Spatial research-only until rights-cleared recordings and the blind human listening pilot produce dimension-specific agreement evidence.
4. Add cross-specialist aggregation only after each specialist has a stable contract and explicit lifecycle state. Preserve independent results and abstentions.
5. Require exact-commit CI, device validation and a separate integration review before any merge or promotion beyond read-only diagnostics.

## DSP settings evolution audit — 2026-12-24

The canonical `DspSettings` snapshot already separates EQ, preamp/headroom, DVC, limiter character and enable state, dither, crossover, speaker policy, virtual bass, adaptive preamp, silence hygiene, auto-bass, auto-gain and effects. The current settings schema is version 7 and individual updates are serialized through a read-modify-write queue.

The live profile application path currently pushes the parametric EQ, DVC, limiter configuration and ceilings, crossover, dither, and route-derived speaker policy. The `AudioEffectsBridge` also exposes bridge calls for the shared intelligence configuration and auto-dynamics configuration, but the main `EqualizerProvider._pushLiveDspCurve` path does not currently send those stored controls. Treat these controls as persisted-but-not-yet-proven-live until their native handlers and every active deck are audited and covered by tests.

Evolution order:
1. Trace each stored setting through UI/provider → canonical snapshot → MethodChannel → native registry → both A/B deck processors; identify dead controls and duplicate sources of truth.
2. Wire only settings whose native handlers and validation are confirmed. Preserve safe defaults (automation stays off unless explicitly enabled), existing saved values, and route safety precedence.
3. Keep manual limiter enable state as a hard user-owned control. Profiles may adjust limiter character, but cannot override the manual switch. Any future track-aware limiter policy must be explicit, per-deck, track-identity-bound, route-aware, and fail closed to the current manual state when evidence or support is missing.
4. Add round-trip, migration, concurrent-update, profile-application, A/B deck, track-change, and manual-limiter-OFF regression tests before changing any default tuning.
5. Only then tune thresholds, attack/release, headroom weights, auto-gain and bass behaviour against measured material and device observations. Do not infer safe settings from one listening session.

No DSP defaults, limiter state, EQ curve, preamp, DVC, or route policy were changed by this audit.

### DSP settings live-wiring implementation — 2026-12-24

The settings-path audit identified a real gap: the native channel handlers, bridge methods, and registry sticky state already supported the shared intelligence and auto-dynamics controls, but the Dart provider's normal live-profile push omitted both channel calls. This meant those advanced settings could be persisted without being sent during profile application.

Fixed in the integration branch:
- `EqualizerProvider._pushLiveDspCurve` now sends the canonical headroom weights, adaptive preamp, adaptive virtual-bass and silence-hygiene settings through `setLiveDspIntelligenceConfig`.
- It also sends auto-bass and auto-gain settings through `setLiveDspAutoDynamicsConfig`.
- Both writes are guarded by the existing profile lease authorization, preserving DJ-transition arbitration.
- The native registry already persists these settings as sticky state and reapplies them when either A/B engine registers, so new decks inherit the current canonical profile.
- Added a MethodChannel serialization regression test for the two adaptive payloads. Limiter enablement is deliberately absent from both payloads; only the existing explicit limiter configuration call owns that manual switch.
- Automation defaults remain OFF. This wiring does not enable new adaptive behaviours for existing profiles whose stored flags are false, and does not alter any EQ, preamp, DVC, limiter or route defaults.

Commits: `68173d9` (live provider wiring), `5bb38e2` (channel payload regression test).

Exact-head validation passed on b9c775ab457bf7e85bc24a391c92f5d39a0adb05: PR CI run 51570539481 and push CI run 51570530635 both succeeded. Flutter analysis/tests, native DSP compilation and unit/integration tests, Android DSP unit tests, release/debug APK builds, APK signature/package checks, and manifest audit passed. The optional Play App Bundle was skipped because the persistent upload-signing key is not configured. Physical-device validation of these newly wired controls and A/B transitions remains outstanding.


### DSP settings control-surface audit — 2026-12-24

The follow-up UI/schema inspection confirms the advanced settings already have user-facing controls rather than being hidden native-only switches. The settings screen exposes auto-bass enhancement and its target/margin/frequency, automatic loudness matching and its target/bias/boost/cut/window, adaptive preamp, automatic virtual bass, silence hygiene, and headroom allocation weights. These controls update the canonical DspSettings snapshot and are included in the screen's commit payload. The model's version-7 JSON reader/writer and copyWith cover the corresponding stored fields; automation defaults remain disabled.

The next quality gate is not to add more toggles or change tuning blindly. It is to prove persistence and live behaviour under lifecycle transitions:
- Add explicit versioned JSON round-trip and legacy migration tests for the advanced fields, including limiter-OFF preservation.
- Exercise rapid consecutive settings edits against the serialized read-modify-write queue.
- Verify both A/B engines receive the same canonical intelligence/auto-dynamics settings after deck creation, track replacement and crossfade handoff.
- Verify manual limiter OFF survives settings commits, profile changes, track changes, route changes and app restart; adaptive payloads must never carry limiter enablement.
- Compare requested settings with native readback/live meters where available, while treating meters as DSP telemetry rather than acoustic measurements.

No tuning defaults or automatic behaviour were enabled by this audit. The current branch remains a draft integration PR and is not merged.


## Experimental autonomy wiring — 2026-12-24

The Equalizer screen now has an opt-in **Autonomous current-track plan** control inside the Psychic adaptive EQ card. In this first stage it:
- runs a fresh background track analysis when enabled and when the current track changes while the Equalizer screen is mounted;
- skips the human plan-review dialog and applies a valid 31-band plan to the active matching deck;
- retains finite-value/31-band checks, audio-content fingerprint, track identity, output-route identity, active-deck identity, and native engine validation;
- retains the existing native adaptive-EQ gain range of -12 to +12 dB and bounded transition time;
- leaves manual DJ EQ and manual limiter enablement independently owned.

This is foreground-screen autonomy, not yet a process-wide autonomous service. A track change during analysis can still cause an identity mismatch and a rejected plan; retry/backoff and background lifecycle orchestration remain to be implemented and tested.

The Psychic adaptive EQ card also exposes live switches for the existing native DSP controls: automatic bass dynamics, automatic loudness dynamics, adaptive preamp, adaptive virtual bass and silence hygiene. These switches update the canonical versioned DspSettings snapshot and push the same settings through the existing A/B registry path. They are engine controls, not proof that Rhythm or Tonal currently drives those algorithms. Existing defaults remain unchanged.

### Specialist activation truth

- Rhythm and Tonal analysis already execute in the background track-analysis pipeline and their independent reports are retained. They are diagnostic proxies, not yet control policies for the live DSP engine.
- Bass character remains a derived report. It does not yet autonomously select or tune bass DSP parameters.
- Spatial remains research-only. No movement estimate is enabled or fed into playback; the matched stationary-panning confounds make that unsafe to promote as a working specialist without additional evidence.
- No specialist confidence threshold, abstention rule, or evidence provenance has been silently rewritten by this change.

### Experimental failure policy

The experiment removes the user-confirmation gate for adaptive EQ, not memory-safety or real-time-engine integrity. Native finite checks, fixed-size plan validation, bounded parameter ranges, callback constraints and engine pass-through on unrecoverable processing failure remain. Deliberately disabling those protections would confound specialist behaviour with memory corruption, uncontrolled output or app crashes and would not produce interpretable evidence.

### Next gates

1. Add tests for the autonomous preference, track-change scheduling, stale-track rejection, and simultaneous analysis requests.
2. Move track-change orchestration out of the screen lifecycle into a service owned by the playback/analysis layer.
3. Add per-deck readback of applied plan fingerprint, specialist inputs, requested parameters and actual native parameters.
4. Design and test real Rhythm-to-dynamics and Tonal-to-EQ control policies before claiming those specialists control playback.
5. Resume Spatial only with a validated movement estimator and explicit stationary-confound tests.
6. Run exact-head Flutter/native/Android CI and build a new APK before device testing. This commit series has not yet been CI-validated.


## Shareable recording identity — 2026-12-24

Psychic specialist reports now include a path-free `trackIdentity` object:
- recording title, artist, album and duration from the existing Resonate Song metadata;
- a ready-to-use external lookup query;
- local library ID, explicitly marked as local-only;
- optional catalog identifier slots for ISRC and MusicBrainz recording/release IDs, with an explicit unavailable status rather than invented values;
- the sampled PCM revision fingerprint, explicitly marked as an internal cache/revision fingerprint and not a globally searchable acoustic fingerprint;
- privacy flags confirming that the local file path and album-art URL are omitted.

The shared `specialistDiagnostics` envelope carries the same identity, and its schema version is now `psychic-specialist-report-0.2.0`. The full report also exposes `trackIdentity` at its root for simpler export and review.

Current Song metadata does not expose ISRC or MusicBrainz IDs, so these remain null until the media-library ingestion path can obtain and persist trusted catalog metadata. Title/artist/album search remains useful but may be ambiguous across remasters, deluxe editions, live recordings and regional releases. When reviewing a report, external research must verify the exact edition before comparing processing decisions. Documented mastering intent, public technical facts, and our inferred expected processing must remain separate.

Unit tests cover populated metadata, missing/unknown metadata, no fabricated catalog IDs, and omission of private file paths. Exact-head CI is pending for this addition.
