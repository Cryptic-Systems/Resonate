# Musical Intelligence editorial refinement — Pilots 1–5

**Status:** Internal editorial refinement complete; independent specialist review and rights clearance remain outstanding.  
**Dataset scope:** 167 examples across five musical pilots.  
**Benchmark boundary:** The separate 33-case benchmark was not edited and was not used as training material.

## Audit findings

The editorial audit found two concentrated template problems:

- **Audio Engineering and DSP Pilot 4:** all 50 prompts used the same “Explain … in audio engineering” stem, and all 50 learning objectives repeated the same generic “accurately and distinguish it from related concepts” construction.
- **Critical Listening Pilot 5:** all 25 learning objectives used the same “Explain or apply the concept” prefix followed by a copy of the prompt.

The prompt and objective structures in Pilots 1–3 were already more varied and task-specific, so their content was retained. The audit did not treat variety as an end in itself: changes were concentrated where the template was suppressing the actual instructional task.

## Changes made

### Pilot 4 — Audio Engineering and DSP

Rewrote all 50 prompts to use varied instructional forms, including practical studio scenarios, troubleshooting, interpretation of meter readings, comparison, calculation and “why” questions. Examples now ask learners to reason about situations such as:

- interpreting a 48 kHz session setting and calculating its Nyquist frequency;
- diagnosing a vocal that distorts after several processors;
- understanding a kick-triggered sidechain on a bass channel;
- distinguishing sample-peak ceiling from reconstructed true peak;
- isolating noise by changing one signal-chain variable at a time; and
- explaining why a nonlinear processor may benefit from oversampling.

Replaced all 50 generic objectives with specific, assessable outcomes. Objectives now name the distinction, calculation, diagnostic method or engineering judgement the example is intended to teach.

### Pilot 5 — Critical Listening and Musical Vocabulary

Replaced all 25 template objectives with specific outcomes. They now target distinctions and behaviours such as timbre versus pitch, texture versus density, dynamics versus loudness, clarifying ambiguous descriptors, separating observation from interpretation, and respecting the text-only audio-perception boundary.

The target responses were retained. This refinement changes instructional framing, not the underlying technical claims. It does not constitute specialist verification of those claims.

### Pilots 1–3

Musical Foundations, Rhythm and Time, and DJ Performance were reviewed for prompt and objective repetition. Their existing prompts and objectives were retained because the audit did not identify the same dataset-wide boilerplate defect. Existing editorial corrections from the earlier QA pass remain in place.

## Integrity and boundary checks

Post-edit checks against the five pilot files:

- 167 examples total: 12 foundations, 36 rhythm/time, 44 DJ performance, 50 audio/DSP, 25 critical listening.
- 137 train / 30 validation / 0 held-out.
- 167 unique IDs, 167 unique normalised prompts and 167 duplicate groups.
- No duplicate group crosses train and validation.
- No exact normalised prompt overlap with the separate 33-case benchmark.
- Pilot 4 generic prompt stem: 0 of 50 remaining.
- Pilot 4 generic objective template: 0 of 50 remaining.
- Pilot 5 generic objective template: 0 of 25 remaining.
- All 167 rows remain `review_status=draft` and `licence_review=pending`.

These checks establish corpus structure and separation only. They do not establish subject-matter correctness, pedagogical effectiveness, cultural adequacy, source provenance or legal clearance. No example is approved for training, and no training or model inference was performed.

## Next gates

1. Obtain independent, qualified specialist reviews using the [specialist review protocol](specialist_review_protocol.md).
2. Resolve required corrections and adjudicate disagreements.
3. Complete separate rights/provenance review with the appropriate owner.
4. Re-run the repository corpus validator and benchmark-separation checks on the reviewed revision.
5. Only then consider promotion; never change review or licence status merely to satisfy automation.
