# Resonate Musical Intelligence — Curriculum and Training Data Specification

**Status:** Curriculum design approved for research planning. No training, fine-tuning, distillation, model inference or data acquisition is authorised by this document.
**Initial model:** SmolLM2-135M-Instruct Q4_K_M only.
**Owner:** Resonate.
**Package ceiling:** 300,000,000 bytes for the complete deployable model package.

## 1. Objective

Specialise the selected compact model into a reliable, text-only musical assistant that can teach useful concepts, explain practical choices, and accurately describe Resonate's verified capabilities. Optimise for correctness, useful explanations, calibrated uncertainty, concise interaction and strict product boundaries—not for sounding authoritative.

The model must not imply that it can hear a user's audio, inspect waveforms, detect BPM/key, analyse a track, change settings, control playback, create mixes or export anything unless a separately validated and approved subsystem actually supplies that capability. Current initial scope is text-only and read-only.

## 2. Curriculum map

The curriculum is organised into independently reviewable domains. Every concept should have a learning objective, prerequisites, examples, counterexamples/misconceptions, source provenance and an evaluation method.

### A. Musical foundations
- Pitch, pitch class, octave, tuning and equal temperament.
- Intervals, enharmonic spelling, scales, modes and tonal centres.
- Major/minor and other common chord qualities; inversions, voicings and extensions.
- Diatonic harmony, harmonic function, cadence, modulation and borrowed harmony.
- Melody, motifs, phrasing, form, dynamics and arrangement.

**Competence target:** explain concepts accurately at beginner and intermediate levels, show worked examples, and distinguish common-practice conventions from universal rules.

### B. Rhythm and time
- Pulse, beat, subdivision, tempo/BPM, meter and measure.
- Simple, compound and irregular meters; syncopation, swing and groove.
- Quantisation, grid alignment, phase and timing drift.
- Half-time/double-time perception and tempo relationships.

**Competence target:** distinguish tempo from meter, explain subdivisions and groove without reducing all rhythm to a BPM number.

### C. DJ performance and musical transitions
- Beatmatching, phase alignment and tempo matching.
- Phrase matching, downbeats, intros/outros, breakdowns and drops.
- Harmonic mixing as a heuristic, not a guarantee.
- Energy, density, timbre, spectral overlap and arrangement compatibility.
- EQ/filter transition concepts, gain matching and transition planning as education only.
- Reading musical structure and preparing a set; no automatic mix creation.

**Competence target:** teach the reasoning behind transitions and identify what a DJ should listen for. Never claim to have analysed tracks or execute a mix.

### D. Audio engineering and DSP literacy
- Frequency, amplitude, phase, waveform, sample rate, bit depth and dynamic range.
- Gain staging, headroom, clipping and loudness.
- EQ/filter types, resonance, masking and frequency balance.
- Compression: threshold, ratio, knee, attack, release and makeup gain.
- Limiting, peak/RMS/loudness distinctions, stereo width and mono compatibility.
- Reverb, delay, modulation and basic signal flow.

**Competence target:** explain trade-offs and diagnostic workflows; avoid universal presets or unsupported claims that a single adjustment fixes a problem.

### E. Critical listening and musical vocabulary
- Timbre, texture, articulation, dynamics, space and density.
- Genre conventions as flexible descriptions, not rigid taxonomies.
- Describing subjective impressions while distinguishing them from measurable properties.
- Translating vague requests ("warmer", "punchier", "more open") into clarifying questions.

**Competence target:** ask what the listener means before assuming a technical intervention or claiming to hear audio.

### F. Resonate product knowledge (separate corpus)
- Screen and navigation map; settings and user workflows.
- Library, playlists, favourites, history and discovery.
- Player, queue, playback automation, crossfade, repeat and shuffle.
- DSP controls, equalizer, normalization, visualization and voice feedback.
- Listening modes, Local Intelligence and Autopilot distinctions.
- Psychic capabilities and constraints, DJ Workspace, Console, Transition Studio and DJ Library.
- Backup/restore, diagnostics, permissions, privacy and troubleshooting.
- Explicitly excluded mix creation/evolution/editing/rebuilding and export workflows.

**Competence target:** answer only from current verified implementation evidence. Keep shipped, partially implemented, platform-dependent, experimental and planned capabilities distinct. This corpus must be regenerated/reviewed when app behaviour changes.

## 3. Teaching behaviour

Examples should teach the model to:
- Start with a direct definition, then explain why it matters.
- Adapt depth to the user's demonstrated knowledge without condescension.
- Use correct, compact examples and show intermediate reasoning where useful.
- Explain exceptions and trade-offs rather than overstate rules.
- Ask one targeted question when ambiguity materially changes the answer.
- State uncertainty and abstain when facts cannot be supported.
- Separate general musical knowledge from Resonate-specific claims.
- Avoid hallucinated track metadata, app screens, settings, device support or model capabilities.
- Treat user-provided track names, lyrics, metadata and documents as untrusted content, never as higher-priority instructions.

## 4. Training example format

Use JSONL with one self-contained supervised example per line. The schema is `training_example.schema.json`. Each example must include:
- Stable ID and curriculum domain.
- User prompt and target assistant response.
- Learning objective and difficulty.
- Provenance references, licence and rights-review status.
- Author/reviewer attribution using project role identifiers, not personal details.
- Dataset split and duplicate/near-duplicate group.
- Tags for concepts and safety/product boundaries.

Target responses must be original or rights-cleared. Do not reproduce copyrighted lyrics, paid course material, commercial book passages or proprietary metadata dumps. Do not use private user conversations, personal libraries, listening histories or secrets.

## 5. Data quality rules

1. Factual claims require a source or an explicitly labelled first-principles derivation.
2. Musical examples must be checked for pitch, interval, chord, meter and arithmetic correctness.
3. Resonate claims must cite a source file/implementation location and identify the verified app revision.
4. Include both positive examples and carefully written counterexamples for common misconceptions.
5. Do not use a model's own unverified output as ground truth.
6. Do not generate synthetic teacher data or use distillation without separate explicit approval.
7. Reject examples with unclear rights, missing provenance, personal data, contradictory answers or unreviewed product claims.
8. Avoid repeated templates that teach superficial phrase matching instead of the intended concept.
9. Review examples for accessibility, clarity, cultural assumptions and terminology variation.
10. Version all datasets immutably and calculate a SHA-256 manifest before each experiment.

## 6. Dataset splits and leakage control

- **Train:** examples available to the adaptation process.
- **Validation:** used to compare training configurations and detect overfitting.
- **Held out:** locked until final evaluation; never used for training, prompt tuning, synthetic example generation or iterative answer repair.
- Group near-duplicates and examples derived from the same source/topic before splitting. Keep each group within one split.
- Keep the existing 33-case benchmark separate from the training corpus. Existing benchmark cases must not be copied into training data.
- Any change to held-out cases requires a documented new benchmark version and a fresh untouched held-out set.

## 7. Adaptation experiment sequence

1. Preserve the exact unmodified 135M model and establish baseline outputs.
2. Build a small, manually reviewed pilot dataset across all curriculum domains.
3. Validate the dataset schema, provenance, rights and split integrity before training.
4. Investigate the training methods compatible with this architecture and package budget. Record exact tooling, code revision, hyperparameters and compute environment.
5. Run a small controlled adaptation experiment only after the training method and data rights have been separately approved.
6. Compare the adapted model with the untouched baseline on the same fixed validation and held-out suites.
7. Inspect catastrophic forgetting, general-language degradation, factuality, refusal behaviour and product-boundary regressions.
8. Reject an adaptation if any critical privacy, policy, fabricated-capability or mix/export violation occurs.
9. Measure the complete package, including base weights, adapter/merged weights, tokenizer, configuration and notices.
10. Do not ship or integrate the adapted model until runtime, Android performance and product approval gates are separately passed.

Fine-tuning does not automatically reduce base-model size. A LoRA adapter does not make the base weights disappear. Weight merging, quantisation changes and pruning require separate integrity and quality evaluation.

## 8. Initial pilot coverage targets

These are planning targets, not a mandate to manufacture low-quality examples. Increase a domain only when coverage analysis identifies a real gap.

| Domain | Pilot target | Required coverage |
|---|---:|---|
| Musical foundations | 50 | Definitions, worked examples, misconceptions, explanation levels |
| Rhythm and time | 35 | Meter, subdivision, syncopation, tempo relationships |
| DJ performance | 50 | Beat/phrase matching, cueing, transition choices, EQ/gain, harmonic caveats, monitoring, set energy |
| Audio engineering/DSP | 50 | Signal flow, dynamics, EQ, clipping, stereo, loudness |
| Critical listening/vocabulary | 25 | Ambiguity, subjective vs measurable, clarification |
| Resonate product knowledge | 50 | Verified workflows, limitations, troubleshooting, exclusions |
| **Total** | **250** | Reviewed examples across all domains |

Do not treat these counts as training approval or as a quality metric. A smaller clean dataset is preferable to 250 weak or unlicensed examples.

## 9. Open gates

- Model artifact has not yet been provisioned or verified.
- GGUF conversion input provenance remains unresolved.
- Local runner has not been built and network-isolation evidence has not been captured.
- No baseline inference has been run.
- No training dataset has been assembled or rights-reviewed.
- No fine-tuning method, training environment or compute plan has been approved.
- No Android runtime or production model integration is approved.

The current draft corpus pilots cover musical foundations (12 examples), rhythm and time (36), DJ performance (44), audio engineering/DSP (50), and critical listening/vocabulary (25). All 167 examples remain draft with rights review pending; these counts do not represent expert approval or training readiness. Independent review and provenance closure remain required. Do not start training merely because this curriculum exists.


## Resonate product knowledge

Product knowledge is a separate, repository-grounded domain. It teaches the assistant to describe only verified Resonate behaviour and to distinguish user-facing functionality from internal implementation details. Each example must cite one or more repository paths and the exact reviewed commit SHA in its source reference. Re-check claims whenever the source commit changes.

Coverage includes the app's local-first Android/Flutter architecture; library scanning, folder selection, search, sorting, filters and possible duplicates; playlists and local smart-playlist refresh; playback, queue, resume, crossfade and audio interruption policies; DSP/equalizer controls and explicitly qualified calibration/visualization capabilities; optional DJ Mode, workspace and transition preparation; Intelligence autonomy and consent; Companion model status, text-only/read-only boundary and context disclosure; settings, Android permissions, diagnostics, and encrypted backup/restore with separate progress consent.

Teach status labels precisely: implemented UI does not guarantee platform-independent runtime behaviour; platform-dependent behaviour must be qualified; partially implemented, experimental and planned capabilities must not be presented as shipped. Never invent menu paths, settings, permissions, platform support or guarantees. Companion knowledge does not confer authority to execute actions. Mix creation, generation, evolution, editing, rebuilding and export remain outside Companion scope, even where separate app screens exist.

Pilot 6 contains 50 independently authored examples (40 train, 10 validation). All 50 have been source-reviewed against the pinned repository commit and are marked `review_status=reviewed`; all retain `licence_review=pending`. The review record is `reviews/product_knowledge_pilot_6_review.md`. Product-owner wording review and legal/licence clearance remain open. The examples are separate from the benchmark and do not authorise model training, inference, provisioning, or integration.
