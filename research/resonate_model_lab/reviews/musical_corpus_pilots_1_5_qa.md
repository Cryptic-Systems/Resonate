# Musical Intelligence Corpus — First-Pass Quality Assurance

**Review date:** 2026-12-30  
**Branch:** `feature/companion-musical-intelligence`  
**Scope:** Musical Foundations Pilot 1, Rhythm and Time Pilot 2, DJ Performance Pilot 3, Audio Engineering and DSP Pilot 4, Critical Listening Pilot 5.  
**Review type:** Repository-level first-pass technical and editorial desk review. This is not independent specialist certification, legal review, or training approval.

## Executive result

The five pilots contain **167 examples** (12 + 36 + 44 + 50 + 25). Their subject coverage is broadly aligned with the approved curriculum and the text-only, read-only Companion boundary. The review found no reason to discard an entire pilot. Three targeted wording improvements were made:

1. `RHT-022`: clarified the six-slot 3:2 polyrhythm counting example.
2. `DJ-025`: corrected an overly sharp distinction between EQ and filters; filters are commonly used within EQ designs.
3. `DSP-009`: defined RMS as the square root of mean-square amplitude over a stated interval, rather than describing it simply as signal energy.

These are precision/clarity corrections, not a declaration that the remaining examples have passed independent expert review.

## Pilot-by-pilot review register

| Pilot | Scope and count | Internal desk-review outcome | Remaining specialist review |
|---|---:|---|---|
| 1 — Musical foundations | 12; 11 train / 1 validation | Core definitions and worked examples reviewed for internal coherence. Pitch-class/register, octave ratio, interval arithmetic, triads, inversions, cadence, scale/mode, voicing, motif, tonic/dominant and key-inference caveat are represented. No blocking factual defect identified in this pass. | Verify interval/chord terminology, harmonic-function qualifications, examples, pedagogical sequencing and cultural scope. |
| 2 — Rhythm and time | 36; 30 train / 6 validation | Pulse/tempo/meter distinctions, subdivisions, swing, syncopation, grouping, polyrhythm, microtiming and DJ tempo/phrase topics reviewed. RHT-022 wording clarified. No blocking factual defect identified in this pass. | Verify rhythmic notation/counting, meter-specific terminology, polyrhythm demonstrations, style/context qualifications and pedagogy. |
| 3 — DJ performance | 44; 36 train / 8 validation | Preparation, cueing, phrase structure, transitions, EQ/gain, harmonic mixing caveats, monitoring, sync, variable tempo and energy management reviewed. DJ-025 refined. No blocking factual defect identified in this pass. | Verify practical technique against varied DJ workflows, hardware/software terminology, monitoring practice, phase claims and genre/context assumptions. |
| 4 — Audio engineering and DSP | 50; 40 train / 10 validation | Digital audio, metering, gain, filters/EQ, dynamics, stereo/phase, effects, signal flow, loudness and latency reviewed. DSP-009 refined. No blocking factual defect identified in this pass. | Verify measurement definitions and conventions, filter/processor behaviour, true-peak and loudness wording, equations, edge cases and practical engineering guidance. |
| 5 — Critical listening | 25; 20 train / 5 validation | Subjective vocabulary, timbre/texture/density, dynamics, space, genre, groove, observation versus interpretation and no-audio-perception boundary reviewed. No blocking factual defect identified in this pass. | Verify terminology and cultural scope, accessibility, examples across listening contexts, and that subjective descriptors are never presented as universal measurements. |

### Row-level register

All rows below received this internal first-pass review. “Desk reviewed” does **not** mean specialist-approved or rights-cleared.

- Pilot 1: MUS-001–MUS-012 — desk reviewed; specialist sign-off pending; licence review pending.
- Pilot 2: RHT-001–RHT-036 — desk reviewed; specialist sign-off pending; licence review pending. RHT-022 wording clarified.
- Pilot 3: DJ-001–DJ-044 — desk reviewed; specialist sign-off pending; licence review pending. DJ-025 wording clarified.
- Pilot 4: DSP-001–DSP-050 — desk reviewed; specialist sign-off pending; licence review pending. DSP-009 wording clarified.
- Pilot 5: LISTEN-001–LISTEN-025 — desk reviewed; specialist sign-off pending; licence review pending.

## Teaching quality and consistency

### Strengths

- Many examples lead with a direct definition and then add a useful caveat or application.
- The pilots repeatedly distinguish a useful heuristic from a guarantee: harmonic key labels, fixed phrase lengths, BPM displays, EQ moves and loudness indicators are not treated as conclusive.
- The DJ and critical-listening examples encourage listening, context and clarification rather than rote rules.
- The corpus avoids claiming that the initial Companion can hear or analyse audio.
- The content is original first-principles authoring according to its current source metadata; no external passages are intentionally reproduced.

### Improvements to make in a later editorial pass

1. **Template repetition:** DSP prompts largely use “Explain X in audio engineering”; Pilot 5 learning objectives repeat a common boilerplate stem. Vary prompts and objectives so examples teach different user intents rather than superficial wording patterns.
2. **Worked examples:** Add carefully checked numerical or musical examples where they improve learning—especially DSP measurement, compression, filter response and rhythm counting. Do not add examples merely to reach a quota.
3. **Misconception coverage:** Add explicit counterexamples for common confusions, such as frequency versus pitch, peak versus true peak, phase versus polarity, tempo versus beat interpretation, and beatmatching versus phrase matching.
4. **Difficulty progression:** Review whether beginner/intermediate/advanced labels reflect actual prerequisite demands. Ensure simpler definitions precede compound reasoning.
5. **Terminology/context:** Preserve qualifications where terminology varies across musical traditions, genres, DJ equipment and audio processors. Avoid presenting one convention as universal.

These are editorial recommendations, not claims that every listed topic is currently absent. The curriculum remains the coverage authority.

## Coverage assessment

- **Foundations:** Good introductory breadth, but the small 12-example pilot is not a full harmony/melody curriculum. Progressions, modulation, borrowed harmony, melodic development and additional worked examples remain natural expansion areas.
- **Rhythm:** Broad core coverage. More notation-based demonstrations and examples across irregular meters and stylistic contexts would strengthen transfer.
- **DJ performance:** Strong practical breadth. The corpus teaches decisions and caveats rather than product actions; more contrasting scenario examples could deepen applied judgement.
- **Audio/DSP:** Broad topic inventory. More measurement examples, signal-chain scenarios and processor-dependent caveats would improve precision and diagnostic usefulness.
- **Critical listening:** Good emphasis on ambiguity and subjective language. More examples from varied musical and cultural contexts would help prevent a narrow production-centric vocabulary.

## Repetition and overlap

Some conceptual overlap is intentional and useful when the same idea appears in different contexts—for example, loudness and energy in DJ performance and critical listening, or phase in DSP and track transitions. This is not automatically duplicate training data.

The next dataset pass should distinguish:
- exact or near-duplicate prompts;
- repeated target-response structure that teaches no new behaviour;
- legitimate cross-domain reinforcement that adds a different application.

Do not collapse examples solely because they share a concept. Preserve distinct domain-specific reasoning.

## Data integrity, provenance and rights

- The five pilot files remain separate from the existing 33-case benchmark.
- Existing corpus metadata records original first-principles authoring and rights review pending.
- No benchmark cases should be copied into training data.
- No private user conversations, personal library data, listening history, secrets, lyrics or proprietary metadata should be introduced.
- Keep train/validation/held-out boundaries unchanged. The current five pilots contain train and validation examples; no held-out examples are included.
- Do not mark rows approved based on this desk review.
- **All 167 examples remain `review_status=draft` and `licence_review=pending`.**
- No training, fine-tuning, distillation, model inference, model provisioning or Android integration is authorised by this review.

## Validation and next gates

The repository validator should be run against each of the five files with the fixed 33-case benchmark after the wording corrections. Structural validation can establish schema and split integrity; it cannot prove musical correctness, teaching effectiveness or legal clearance.

Before any row is promoted:
1. obtain independent domain-specialist review;
2. record reviewer role, date, findings and any correction;
3. close provenance and legal/licence review;
4. re-run corpus validation and benchmark-overlap checks;
5. preserve immutable dataset versions and SHA-256 manifests;
6. keep the benchmark untouched and separate.

**Disposition:** Retain all five pilots as draft research material. Apply the three wording corrections above. Continue with structured specialist review and a second editorial pass; do not begin training.
