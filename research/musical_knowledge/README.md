# Resonate Musical Knowledge Foundation

**Status:** 252 of 252 non-product technical/musical records are AI-assistant-approved across musical foundations, DJ performance, audio engineering/DSP, live sound reinforcement, and studio production/sound design. This is transparent AI technical verification, not human specialist certification. The separate product corpus contains 129 records: 7 owner-approved (Pilot 20) and 122 drafts. No production knowledge package is approved or bundled.

- Resonate Product / Intelligence and DSP Pilot 9: records/resonate_product_intelligence_dsp_pilot_9.jsonl (5 draft records covering serialized Media3 reconnects, revision-safe native snapshot reconciliation, disposal invalidation of pending startup/state reads, read-only provider state projection, and active Android audio-session identity changes/loss).
- Resonate Product / Intelligence and DSP Pilot 10: `records/resonate_product_intelligence_dsp_pilot_10.jsonl` (5 draft records covering playback mismatch diagnostics, guarded terminal recovery, bounded local diagnostics, sanitization boundaries, and playback checkpoint/heartbeat evidence).
- Resonate Product / Intelligence and DSP Pilot 11: `records/resonate_product_intelligence_dsp_pilot_11.jsonl` (6 draft records covering Media3 player-error snapshot visibility, error-classification limits, exact queue-load acknowledgement, command acceptance versus playback readiness, Dart queue commit boundaries after failure, and standby-error crossfade abort behaviour).
- Resonate Product / Intelligence and DSP Pilot 12: `records/resonate_product_intelligence_dsp_pilot_12.jsonl` (6 draft records covering slow standby-preload deferral, failed-preload gapless fallback, exact transition-pair retry suppression, native standby preparation timeout, guarded audible recovery eligibility, and communication/audio-focus fail-closed boundaries).
- Resonate Product / Intelligence and DSP Pilot 13: `records/resonate_product_intelligence_dsp_pilot_13.jsonl` (6 draft records covering process-death queue/position recovery, durable resume checkpoint policy, live native-session reattachment, staged Media3 handoff, live-versus-persisted state authority, and context-specific resume/user-intent policy).
- Resonate Product / Intelligence and DSP Pilot 14: `records/resonate_product_intelligence_dsp_pilot_14.jsonl` (6 draft records covering missing/hidden library entries during restore, duplicate-ID occurrence ambiguity, malformed per-song resume-map data, bounded native canonical-deck rebinding, partial Media3 handoff failure, and asynchronous command invalidation on disposal).
- Resonate Product / Intelligence and DSP Pilot 15: `records/resonate_product_intelligence_dsp_pilot_15.jsonl` (6 draft records covering command acknowledgement versus audible output, stale state-read ordering, canonical-deck snapshot publication, diagnostic evidence limits, bounded queue-binding acknowledgement, and playback-state ownership).
- Resonate Product / Intelligence and DSP Pilot 16: `records/resonate_product_intelligence_dsp_pilot_16.jsonl` (6 draft records covering app/native signal layers, player-error message limits, buffering/progress evidence, audio-focus and communication blockers, output-route evidence, and uncertainty-aware diagnosis).
- Resonate Product / Intelligence and DSP Pilot 17: `records/resonate_product_intelligence_dsp_pilot_17.jsonl` (6 draft records covering communication/focus play rejection, bounded focus-loss auto-resume eligibility, resume-seek failure handling, non-destructive queue restoration, standby-preload failure recovery, and guarded completion-watchdog advancement).
- Resonate Product / Intelligence and DSP Pilot 18: `records/resonate_product_intelligence_dsp_pilot_18.jsonl` (6 draft records covering evidence-versus-interpretation communication, minimal discriminating troubleshooting questions, safe player/queue/route checks, command acknowledgement versus observed state, escalation when evidence is insufficient, and user-intent/privacy-preserving recovery guidance).
- Resonate Product / DJ Workspace Pilot 19: `records/resonate_product_dj_workspace_pilot_19.jsonl` (6 draft records covering mix-occurrence identity, source cue versus mix-timeline time bases, gain/playback-rate bounds, track and transition lock invariants, exact-pair transition and automation preservation, and execution-plan validation/fallback behaviour).
- Resonate Product / DJ Workspace Pilot 20: `records/resonate_product_dj_workspace_pilot_20.jsonl` (7 owner-approved records covering project/execution/render-plan stages, saved-project renderer constraints, immutable export manifests, sample-frame timeline reconciliation, transition SFX validation, export-job lifecycle evidence and the unverified preview/export parity boundary).
- Resonate Product / Backup and Restore Pilot 21: `records/resonate_product_backup_pilot_21.jsonl` (6 draft records covering backup scope and separate progress consent, authenticated encryption, local recovery-passphrase protection, staged publication and consent-generation checks, consistent SQLite progress snapshots, and journalled restore/rollback/finalization).

## Purpose

Build a trustworthy, offline knowledge layer for Resonate Companion. The knowledge layer supplies verified domain information and product-grounded facts to a language model, rather than relying on model parameters alone.

This is a research design milestone. It does not add an Android runtime, alter the APK, expose generative inference, or change Companion permissions. The user has authorised model training as the next milestone after dataset assembly, rights/licensing review, benchmark preparation and baseline evaluation; no training run has yet been executed.

## Design principles

1. Knowledge before generation: facts and product claims need inspectable sources independent of model output.
2. Offline by construction: no runtime web search, cloud retrieval, telemetry or remote teacher.
3. Evidence attached to every claim: source identity, locator, version/date where applicable, reviewer status and provenance.
4. Separate domains: music theory, rhythm, DJ practice, audio engineering/DSP, studio production/sound design and Resonate product behaviour have distinct evidence requirements.
5. No silent inference: unsupported gaps, conflicts and uncertainty remain visible.
6. Model as explainer, not authority: it may summarise retrieved material but cannot invent evidence, controls, capabilities or measurements.
7. Deterministic boundaries: privacy, consent, capability and action restrictions are enforced outside the model.
8. Evaluation separation: existing benchmark cases and outputs remain evaluation-only.

## Initial subject areas

- Musical foundations: pitch, frequency, intervals, scales, keys, chords, harmony and terminology.
- Rhythm and meter: pulse, beat, subdivision, tempo, meter, time signatures, syncopation, swing and polyrhythm.
- DJ performance: beatmatching, tempo matching, beat-phase alignment, phrasing, transitions, cueing, gain staging and monitoring.
- Audio engineering and DSP: signal flow, filters, equalisation, dynamics, compression, clipping, headroom, stereo, effects, sampling and digital audio.
- Studio production and sound design: DAW sessions, audio/MIDI, recording, sequencing, editing, arrangement, synthesis, sampling, sound design and production workflows.
- Resonate product knowledge: implemented features, platform-dependent behaviour, settings, permissions, limitations, privacy, troubleshooting and explicit non-capabilities.

## Documents

- Architecture and governance: architecture_and_governance.md
- Knowledge record schema: knowledge_record.schema.json
- Human-readable source register: source_register.md
- Machine-readable source registry: sources.json
- Deterministic validator: tools/validate_knowledge.py (JSON Schema, source identity/URL, citation locator/support and promotion-gate checks)
- Validator tests: tests/test_validate_knowledge.py
- CI: .github/workflows/musical-knowledge-validation.yml (branch/path-scoped)
- Musical Foundations Pilot 1: records/musical_foundations_pilot_1.jsonl (8 AI-assistant-approved records covering pitch, intervals, major scales, triads, tempo, pulse, simple meter and compound meter).
- Musical Foundations Pilot 2: records/musical_foundations_pilot_2.jsonl (4 AI-assistant-approved records covering minor scales and key relationships, seventh chords, inversions, Roman-numeral analysis and basic harmonic function).
- Musical Foundations Pilot 3: records/musical_foundations_pilot_3.jsonl (4 AI-assistant-approved records covering diatonic modes, consonance and dissonance, cadence types and phrase endings, and voice leading).
- Musical Foundations Pilot 4: records/musical_foundations_pilot_4.jsonl (4 AI-assistant-approved records covering harmonic progressions and function, secondary dominants and tonicization, non-chord tones, and melodic contour/motivic development).
- Musical Foundations Pilot 5: records/musical_foundations_pilot_5.jsonl (4 AI-assistant-approved records covering chord extensions and added notes, modal mixture, modulation and pivot chords, and blues harmony/melody).
- DJ Performance Pilot 1: records/dj_performance_pilot_1.jsonl (4 AI-assistant-approved records covering tempo versus pitch/key control, beatmatching and phase alignment, phrase matching, and cue points).
- DJ Performance Pilot 2: records/dj_performance_pilot_2.jsonl (4 AI-assistant-approved records covering transition selection, crossfader and crossfade curves, bass swaps and frequency-aware transitions, and gain staging/headphone monitoring).
- DJ Performance Pilot 3: records/dj_performance_pilot_3.jsonl (4 AI-assistant-approved records covering beat juggling and cue/loop preparation, scratching fundamentals, beat-synchronised effects, and live-set preparation and recovery).
- DJ Performance Pilot 4: records/dj_performance_pilot_4.jsonl (4 AI-assistant-approved records covering harmonic mixing and key-analysis limitations, open-format genre transitions, observational crowd reading, and flexible set structure and pacing).
- DJ Performance Pilot 5: records/dj_performance_pilot_5.jsonl (4 AI-assistant-approved records covering beatgrid diagnosis/correction, manual beatmatching and phase adjustment, microphone operation and feedback, and headphone/booth monitoring).
- Audio Engineering and DSP Pilot 1: records/audio_engineering_dsp_pilot_1.jsonl (4 AI-assistant-approved records covering signal flow/gain staging, EQ and filters, dynamics processing, and digital audio fundamentals).
- Audio Engineering and DSP Pilot 2: records/audio_engineering_dsp_pilot_2.jsonl (6 AI-assistant-approved records covering stereo imaging, polarity/phase and comb filtering, delay, reverb, modulation effects, and distortion/saturation).
- Audio Engineering and DSP Pilot 3: records/audio_engineering_dsp_pilot_3.jsonl (6 AI-assistant-approved records covering sampling/resampling, FFT/spectral analysis, crossovers/filter slopes, loudness metering, noise/SNR, and latency/buffering).
- Audio Engineering and DSP Pilot 4: records/audio_engineering_dsp_pilot_4.jsonl (6 AI-assistant-approved records covering audio formats and codecs, FIR/IIR filters and group delay, dither/noise shaping, audio restoration, psychoacoustic masking, and critical listening).
- Audio Engineering and DSP Pilot 5: records/audio_engineering_dsp_pilot_5.jsonl (6 AI-assistant-approved records covering room acoustics, microphone design and placement, acoustic feedback, monitoring and calibration, mastering/delivery, and repeatable audio measurement).
- Audio Engineering and DSP Pilot 6: records/audio_engineering_dsp_pilot_6.jsonl (6 AI-assistant-approved records covering time-stretching and pitch-shifting, convolution reverb, sidechain and multiband dynamics, binaural HRTFs, routing/sends/returns, and plugin oversampling).
- Live Sound Reinforcement Pilot 1: records/live_sound_reinforcement_pilot_1.jsonl (6 AI-assistant-approved records covering loudspeaker directivity and audience coverage, main PA placement and vertical coverage, fill-loudspeaker delay alignment, subwoofer arrays/cardioid coverage, coverage verification, and safe-listening monitoring).
- Live Sound Reinforcement Pilot 2: records/live_sound_reinforcement_pilot_2.jsonl (6 AI-assistant-approved records covering wireless microphone RF signal chains, frequency coordination/intermodulation, RF scanning, antenna diversity/multipath, antenna distribution/RF path budgeting, and dropout diagnosis).
- Live Sound Reinforcement Pilot 3: records/live_sound_reinforcement_pilot_3.jsonl (6 AI-assistant-approved records covering production advance, stage plots, input lists, console patch mapping, line checks, and soundcheck/rehearsal workflow).
- Live Sound Reinforcement Pilot 4: records/live_sound_reinforcement_pilot_4.jsonl (6 AI-assistant-approved records covering digital-console scenes and show files, recall-safe parameters, DCA/VCA groups versus audio subgroups, mute groups, talkback routing, and virtual soundcheck).
- Live Sound Reinforcement Pilot 5: records/live_sound_reinforcement_pilot_5.jsonl (6 AI-assistant-approved records covering system commissioning, loudspeaker polarity verification, transfer-function/coherence measurement, STI/STIPA, network-audio clock synchronisation, and structured no-audio fault isolation).
- Live Sound Reinforcement Pilot 6: records/live_sound_reinforcement_pilot_6.jsonl (6 AI-assistant-approved records covering redundancy design, backup-path/failover verification, contingency planning, emergency show-stop procedures, production communications, and changeover/handover).
- Live Sound Reinforcement Pilot 7: records/live_sound_reinforcement_pilot_7.jsonl (6 AI-assistant-approved records covering stage-monitor architectures, monitor-bus/pre-fader routing, performer-specific mix building, IEM signal paths and modes, IEM fit/ambience, and hearing conservation).
- Live Sound Reinforcement Pilot 8: records/live_sound_reinforcement_pilot_8.jsonl (6 AI-assistant-approved records covering FOH listening position, mono/stereo audience mixes, matrix outputs, independent livestream/recording mixes, subgroup routing, and PFL/AFL/CUE/SIP solo monitoring).
- Live Sound Reinforcement Pilot 9: records/live_sound_reinforcement_pilot_9.jsonl (6 AI-assistant-approved records covering AoIP architecture, network topology and VLANs, multicast/IGMP, QoS, AES67 interoperability, and systematic network-audio fault diagnosis).
- Live Sound Reinforcement Pilot 10: records/live_sound_reinforcement_pilot_10.jsonl (6 AI-assistant-approved records covering recording-plan selection, analogue/digital splits and gain ownership, direct-output tap points, multitrack recording verification, digital synchronisation, and broadcast delivery).
- Live Sound Reinforcement Pilot 11: records/live_sound_reinforcement_pilot_11.jsonl (6 AI-assistant-approved records covering partyline and matrix intercom architecture, two-wire cabling and termination, matrix routing and private calls, wireless intercom coverage and roaming, IFB cue paths, and channel planning and comms checks).
- Live Sound Reinforcement Pilot 12: records/live_sound_reinforcement_pilot_12.jsonl (6 AI-assistant-approved records covering venue design briefs, audience geometry surveys, balcony shadow zones, central-cluster versus distributed system architecture, architectural/structural/services coordination, and multipurpose venue coverage configurations).
- Live Sound Reinforcement Pilot 13: records/live_sound_reinforcement_pilot_13.jsonl (6 AI-assistant-approved records covering finite line-source behaviour, element coupling/interference, array length and splay geometry, near-to-far coverage optimization, prediction-software limitations, and safe mechanical/rigging design boundaries).
- Live Sound Reinforcement Pilot 14: records/live_sound_reinforcement_pilot_14.jsonl (6 AI-assistant-approved records covering production electrical load schedules, venue-supply compatibility, temporary distribution/protection responsibilities, cable routing/environmental protection, inspection and safe isolation, and generator coordination).
- Live Sound Reinforcement Pilot 15: records/live_sound_reinforcement_pilot_15.jsonl (6 AI-assistant-approved records covering amplifier output-rating conditions, loudspeaker impedance/load behaviour, series/parallel/bridge configurations, amplifier-to-speaker matching, thermal/mechanical protection and limiting, and amplifier status diagnostics).
- Studio Production and Sound Design Pilot 3: records/studio_production_sound_design_pilot_3.jsonl (6 AI-assistant-approved records covering FM carrier/modulator and sidebands, operator algorithms/ratios/feedback, ring modulation, hard oscillator sync, FM versus PM terminology, and digital-synthesis aliasing).
- Studio Production and Sound Design Pilot 2: records/studio_production_sound_design_pilot_2.jsonl (6 AI-assistant-approved records covering oscillator waveforms/harmonics, subtractive synthesis/signal flow, filters/cutoff/resonance, ADSR envelopes, LFO modulation, and synthesizer routing/voices/polyphony).
- Studio Production and Sound Design Pilot 1: records/studio_production_sound_design_pilot_1.jsonl (6 AI-assistant-approved records covering DAW project/session organisation, audio versus MIDI, MIDI sequencing, audio recording/input/monitoring, clip-based non-destructive editing, and musical arrangement).

- Studio Production and Sound Design Pilot 4: records/studio_production_sound_design_pilot_4.jsonl (6 AI-assistant-approved records covering wavetable synthesis/table scanning, additive synthesis/partial control, granular synthesis/grain parameters, sampling/multisampling, sample looping/interpolation, and resampling/sample-rate conversion).\n\n- Studio Production and Sound Design Pilot 5: records/studio_production_sound_design_pilot_5.jsonl (6 draft records covering drum-pattern roles/layering, step sequencing/subdivision, groove/swing/microtiming, velocity/accents/ghost notes, probability/controlled variation, and sample-based beat construction/chopping/pad mapping).\n\n## Review and approval policy

- Resonate product records can be approved after source-grounded owner review. Record the reviewer as `owner-product-reviewer`, set `independent: false`, and change provenance from `ai_assisted_unreviewed` to `ai_assisted_human_verified` only after the human has checked and corrected the content against its pinned implementation evidence.
- Music theory, rhythm, DJ performance, audio engineering/DSP, live sound reinforcement, and studio-production technical records may receive explicit AI-assistant technical approval after source-by-source verification, claim-to-source checking, technical consistency checks and correction of identified defects. Record `ai_assistant_verified` provenance, `ai_assistant_approved` review status, reviewer role `ai-assistant-technical-verifier`, `independent: false`, and decision `accept`.
- AI-assistant approval is not human specialist certification or independent review. Product records remain exclusively subject to explicit owner review against pinned implementation evidence; AI-assistant approval is prohibited for product knowledge.
- The validator enforces these metadata and domain boundaries. It cannot establish a human reviewer's qualifications or guarantee the truth of a claim.
- Review decisions must be recorded per record with date, reviewer role, independence, decision and concise notes. Never claim independent review when it did not occur.

## Promotion states

draft → source_checked → reviewed → approved → packaged

A record may also be rejected or superseded. Only approved records may enter a production knowledge package. Each transition must be auditable. Owner review is not represented as independent specialist review.

## Current boundary

The source register, Musical Foundations Pilots 1–5, DJ Performance Pilots 1–5, Audio Engineering and DSP Pilots 1–6, Live Sound Reinforcement Pilots 1–15, Studio Production and Sound Design Pilots 1–14, and Resonate Product Pilots 1–20 are present. The product corpus contains 129 records across 22 pilot files: 7 owner-approved records in Pilot 20 and 122 drafts across the other product pilots, including all six Pilot 21 records and all six Pilot 22 records. All 252 non-product technical/musical records are now marked AI-assistant-approved, with source provenance and review notes. This status is auditable but is not human specialist certification. No production knowledge package is approved or bundled. The deterministic validator checks JSONL syntax/schema, unique record IDs across the combined corpus, source-registry membership and URL agreement, citation locators/support claims, and review/promotion gates. CI runs the validator and unit tests on scoped changes to this branch, including the complete corpus. Passing structural validation does not establish musical or technical correctness or specialist approval. Model training is the next authorised milestone after preparing a reproducible dataset, checking source/licensing constraints, separating training/development/held-out evaluation data, and establishing baseline comparisons. Runtime integration, APK changes and release remain separate and unapproved.

- Studio Production and Sound Design Pilot 6: records/studio_production_sound_design_pilot_6.jsonl (6 AI-assistant-approved records covering one-shot sample start/length/envelopes/pitch, transient attack/sustain shaping, sample-layer roles/onset/polarity interactions, drum tuning, percussion processing, and drum-bus/parallel processing).

- Studio Production and Sound Design Pilot 7: records/studio_production_sound_design_pilot_7.jsonl (6 AI-assistant-approved records covering flexible song-section function, energy/density/dynamic arc, transitions and anticipation, motif development, instrumentation/register/roles, and time-based musical automation).

- Studio Production and Sound Design Pilot 8: records/studio_production_sound_design_pilot_8.jsonl (6 AI-assistant-approved records covering recording input chains and gain calibration, microphone placement and acoustic capture, monitoring and latency, multiple takes and comping, performance editing and crossfades, and overdubbing/session quality control).

- Studio Production and Sound Design Pilot 9: records/studio_production_sound_design_pilot_9.jsonl (6 AI-assistant-approved records covering static mix balance and priorities, frequency masking diagnosis, corrective and creative EQ, musical compression, group/bus and parallel processing, and mix translation with mono/reference checks).

- Studio Production and Sound Design Pilot 10: records/studio_production_sound_design_pilot_10.jsonl (6 AI-assistant-approved records covering mix automation rides, dynamic EQ, external sidechain compression, parallel compression, advanced routing and sends/returns, and mix-session organisation/revision readiness).

- Studio Production and Sound Design Pilot 11: records/studio_production_sound_design_pilot_11.jsonl (6 AI-assistant-approved records covering mastering scope and mix preparation, programme loudness and target specifications, true-peak limiting, limiter/transient trade-offs, bit-depth reduction and dither, and master delivery quality control).

- Studio Production and Sound Design Pilot 12: records/studio_production_sound_design_pilot_12.jsonl (6 AI-assistant-approved records covering vocal doubles and layering, harmony stacks, de-essing, vocal EQ/compression, vocal reverb/delay, and lead-vocal placement/automation).

- Studio Production and Sound Design Pilot 13: records/studio_production_sound_design_pilot_13.jsonl (6 AI-assistant-approved records covering layered synthesis, resampling workflows, creative sampling and slicing, granular textures, synthesised bass design, and evolving soundscapes).

- Studio Production and Sound Design Pilot 14: records/studio_production_sound_design_pilot_14.jsonl (6 AI-assistant-approved records covering physical-modelling synthesis, spectral resynthesis, vocoder/cross-synthesis, effects-chain architecture, rhythmic gating/stutter, and transition-effect design).

- Resonate Product / DJ Workspace Pilot 1: `records/resonate_product_dj_workspace_pilot_1.jsonl` (6 draft records covering Workspace and DJ Console boundaries, manual mix authoring, canonical project persistence, Transition Studio preview disclosures, execution-plan versus renderer boundaries, and offline export lifecycle).

- Resonate Product / Playback and Library Pilot 2: `records/resonate_product_playback_library_pilot_2.jsonl` (6 draft records covering playback authority and Media3 runtime, queue lifecycle, library scanning and visibility, playlists and smart playlists, intelligent queue planning and Mode policy, and resume checkpoints).

- Resonate Product / Intelligence and DSP Pilot 3: `records/resonate_product_intelligence_dsp_pilot_3.jsonl` (6 draft records covering local Intelligence architecture and session context, recommendation scoring/confidence and DJ continuity evidence, sampled DJ PCM analysis and confidence limits, Intelligence Autopilot consent and playback authority, DJ transition planning and execution-plan validation, and native DSP/EQ/gain/crossfade boundaries).

- Resonate Product / Intelligence and DSP Pilot 4: `records/resonate_product_intelligence_dsp_pilot_4.jsonl` (6 draft records covering bounded local listening-pattern learning and preference interpretation, post-creation mix outcome continuity, DJ analysis readiness and measured-versus-inferred features, transition risk and beat-drift correction, automatic transition gain/EQ, and live DSP telemetry/control arbitration).


- Resonate Product / Intelligence and DSP Pilot 5: `records/resonate_product_intelligence_dsp_pilot_5.jsonl` (6 draft records covering generation-bound DJ action feedback and recovery, strategy-specific transition outcome learning, transition planning versus actual playback execution, analysis scheduling/checkpoint/retry lifecycle, active audio output route uncertainty, and local privacy-safe diagnostics).

- Resonate Product / Intelligence and DSP Pilot 6: `records/resonate_product_intelligence_dsp_pilot_6.jsonl` (6 draft records covering audio-focus interruption and bounded auto-resume, user transport authority and live-output preemption, transition-aware completion ownership/recovery, listening-history outcome semantics, explicit versus implicit resume checkpoints, and playback operation serialization).

- Resonate Product / Intelligence and DSP Pilot 7: `records/resonate_product_intelligence_dsp_pilot_7.jsonl` (5 draft records covering serialized workspace handoffs and destination readiness, stale crossfade guards after transport/queue changes, DJ execution-plan revalidation, pair/strategy-specific transition outcome attribution, and atomic mix-project revision conflict handling).

- Resonate Product / Intelligence and DSP Pilot 8: `records/resonate_product_intelligence_dsp_pilot_8.jsonl` (5 draft records covering completion recovery during crossfades, stale queue-plan rejection, atomic Media3 queue reconciliation, live queue-edit continuity, and native queue-load acknowledgement).


- Resonate Product / Privacy, Permissions and Diagnostics Pilot 22: `records/resonate_product_privacy_pilot_22.jsonl` (6 draft records covering local data and Android backup boundaries, independent permission capabilities, diagnostic content, selective redaction and bounded retention, user-directed diagnostic export, and the reviewed local Intelligence/network boundary).
