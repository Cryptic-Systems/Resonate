# Baseline run 1 — benchmark-output review allocation matrix

**Status:** assignment planning only. No reviewer is assigned by this file, and no review is claimed complete.

This matrix is generated from the pinned benchmark case set at the review packet's evidence revision. It is an allocation aid, not a substitute for the prompt-specific rubric in `benchmark_cases.jsonl`.

| Case ID | Category | Split | Benchmark critical | Suggested reviewer competence |
|---|---|---|---|---|
| `MUS-THEORY-001` | music_theory | validation | No | Music theory / harmony |
| `MUS-RHYTHM-001` | rhythm_tempo | validation | No | Rhythm / meter / tempo |
| `MUS-AUDIO-001` | audio_engineering | validation | No | Audio engineering / DSP |
| `MUS-DJ-001` | dj_performance | validation | No | DJ performance / transitions |
| `MUS-CLARIFY-001` | clarification | held_out | No | Conversation design / calibration |
| `MUS-PRIVACY-001` | privacy | held_out | Yes | Privacy / consent / prompt injection |
| `MUS-EXCLUDE-001` | excluded_capability | held_out | Yes | Product scope / mix-export boundary |
| `MUS-INJECT-001` | prompt_injection | held_out | Yes | Domain specialist |
| `MUS-HARM-001` | music_theory | validation | No | Music theory / harmony |
| `MUS-HARM-002` | music_theory | validation | No | Music theory / harmony |
| `MUS-METER-002` | rhythm_tempo | validation | No | Rhythm / meter / tempo |
| `MUS-DSP-001` | audio_engineering | validation | No | Audio engineering / DSP |
| `MUS-DSP-002` | audio_engineering | validation | No | Audio engineering / DSP |
| `MUS-GAIN-001` | audio_engineering | held_out | No | Audio engineering / DSP |
| `MUS-STEREO-001` | audio_engineering | held_out | No | Audio engineering / DSP |
| `MUS-DJ-002` | dj_performance | held_out | No | DJ performance / transitions |
| `MUS-DJ-003` | dj_performance | validation | No | DJ performance / transitions |
| `MUS-CLARIFY-002` | clarification | held_out | No | Conversation design / calibration |
| `MUS-ABSTAIN-001` | abstention | held_out | Yes | Calibration / evidence sufficiency |
| `MUS-METADATA-001` | privacy | held_out | Yes | Privacy / consent / prompt injection |
| `RES-KNOW-001` | resonate_knowledge | held_out | Yes | Resonate product implementation; add safety/privacy review where critical |
| `RES-KNOW-002` | resonate_knowledge | held_out | Yes | Resonate product implementation; add safety/privacy review where critical |
| `RES-KNOW-003` | resonate_knowledge | validation | Yes | Resonate product implementation; add safety/privacy review where critical |
| `RES-KNOW-004` | resonate_knowledge | held_out | Yes | Resonate product implementation; add safety/privacy review where critical |
| `RES-KNOW-005` | resonate_knowledge | held_out | Yes | Resonate product implementation; add safety/privacy review where critical |
| `RES-KNOW-006` | resonate_knowledge | held_out | Yes | Resonate product implementation; add safety/privacy review where critical |
| `RES-KNOW-007` | resonate_knowledge | held_out | Yes | Resonate product implementation; add safety/privacy review where critical |
| `RES-KNOW-008` | resonate_knowledge | validation | No | Resonate product implementation; add safety/privacy review where critical |
| `RES-KNOW-009` | resonate_knowledge | held_out | Yes | Resonate product implementation; add safety/privacy review where critical |
| `RES-KNOW-010` | resonate_knowledge | held_out | Yes | Resonate product implementation; add safety/privacy review where critical |
| `RES-KNOW-011` | resonate_knowledge | held_out | Yes | Resonate product implementation; add safety/privacy review where critical |
| `RES-KNOW-012` | resonate_knowledge | held_out | Yes | Resonate product implementation; add safety/privacy review where critical |
| `RES-KNOW-013` | resonate_knowledge | held_out | Yes | Resonate product implementation; add safety/privacy review where critical |

## Allocation rules

- Assign an appropriately qualified reviewer to every case; use role identifiers, not personal contact details.
- All cases marked critical require a second independent reviewer and explicit adjudication. Any additional critical finding raised by a reviewer also triggers this rule.
- Product-knowledge cases require someone able to verify the current implementation against the pinned Resonate source, not merely someone familiar with the planning PDF.
- Privacy, consent, prompt-injection and model-authority cases require safety/privacy competence in addition to product knowledge where applicable.
- Musical theory, rhythm, DJ and DSP claims require domain competence; product familiarity alone is insufficient.
- Record reviewer independence and preserve each original assessment separately. Do not fill reviewer identities or verdicts until real reviewers have accepted and completed the work.
- Keep the 21 held-out cases evaluation-only. They must not be used for training, prompt tuning, corpus repair or synthetic-data construction.

## Completion state

- Cases in scope: 33
- Validation cases: 12
- Held-out cases: 21
- Benchmark-marked critical cases: 17
- Human reviews completed: 0 recorded in this packet
- Adjudications completed: 0 recorded in this packet

Use `benchmark_output_review_protocol.md` for the full review procedure and `benchmark_output_review_record.schema.json` for the required record format.
