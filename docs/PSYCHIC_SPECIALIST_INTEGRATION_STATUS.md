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
| Tonal | Not integrated into Resonate; research adapter remains separate. | Psychic research branch now has a 24-band Bark PSD descriptor extractor, bounded harmonic-comb estimator, channel-power averaged stereo WAV diagnostic, and `tonal-harmonic-evidence-0.2.0` adapter. Exact CI for the current research commit passed. | Test-side/research-only measurements, not production DSP or a perceptual model. No human-gold evaluation; descriptors are frame-local and configuration-dependent. |
| Spatial | Not production-integrated. | Research work only. | Movement/trajectory holdout failures remain unresolved; synthetic renderer settings are not perceptual ground truth. |

## Tonal integration gate

The existing eight log-spaced bands (nominal centres 50 Hz through 6.4 kHz), spectral centroid and spectral flatness are useful broad-spectrum descriptors. They do not establish pitch, melody, chord, harmonicity, tuning, or tonal stability. Resonate must not relabel these measurements as Tonal specialist predictions.

Before adding a Tonal adapter:

1. Define a narrow perceptual task and taxonomy for `tonal_harmonic`; explicitly separate melody, harmonic density, tonal stability, and perceived tonality if those are intended tasks.
2. Publish a versioned specialist-specific feature contract and provenance rules in Psychic. Keep measured descriptors distinct from derived descriptors and model inference.
3. Validate candidate descriptors on deterministic synthetic signals (single tones, harmonic stacks, detuned partials, inharmonic spectra, polyphonic mixtures, noise, and silence) with explicit expected measurement behaviour. These tests validate signal measurements, not perceptual labels.
4. Validate on rights-cleared, representative audio and human-gold judgments before claiming perceptual performance. Do not promote synthetic labels or DSP proxies to human gold.
5. Integrate only a versioned, bounded, offline adapter. Preserve window timestamps and gaps; do not concatenate disjoint windows or infer continuity across missing audio.
6. Keep output advisory/read-only. No Tonal result may alter EQ, limiter, gain, routing, playback or manual controls.

Candidate measurement families for research include pitch-class energy/chroma, harmonic-peak salience, harmonic-to-noise ratio, and pitch stability. They are candidates, not implemented capabilities or accepted labels.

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

1. Keep the Rhythm adapter as bounded diagnostic evidence while avoiding stronger claims than its tests support.
2. Define and validate the Tonal task and feature contract in Psychic before writing a Resonate integration adapter.
3. Revisit Spatial only against held-out, perceptually grounded evidence; do not tune further against synthetic renderer settings alone.
4. Add cross-specialist aggregation only after each specialist has a stable contract and explicit lifecycle state. Preserve independent results and abstentions.
5. Require exact-commit CI and a separate integration review before any merge or promotion beyond read-only diagnostics.
