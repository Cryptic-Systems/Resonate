# Specialist Review Protocol — Musical Intelligence Pilots 1–5

**Status:** Review preparation only. This protocol does not authorise training, fine-tuning, distillation, model inference, model provisioning or Android integration.

## Purpose

Provide domain specialists with a consistent, auditable way to review the 167 examples in the first five musical-intelligence pilots. The objective is to identify incorrect teaching, unsupported generalisations, weak pedagogy, ambiguity, and unsafe or misleading claims before any training-data approval is considered.

This is a human review process. JSON Schema validation and corpus integrity checks cannot establish subject-matter correctness or teaching effectiveness.

## Review package

| Pilot | File | Domain | Examples |
|---|---|---|---:|
| 1 | `datasets/musical_foundations_pilot_1.jsonl` | Musical foundations and theory | 12 |
| 2 | `datasets/rhythm_time_pilot_2.jsonl` | Rhythm, meter and time | 36 |
| 3 | `datasets/dj_performance_pilot_3.jsonl` | DJ performance and transitions | 44 |
| 4 | `datasets/audio_engineering_dsp_pilot_4.jsonl` | Audio engineering and DSP | 50 |
| 5 | `datasets/critical_listening_pilot_5.jsonl` | Critical listening and vocabulary | 25 |

The three internally corrected examples are RHT-022, DJ-025 and DSP-009. Reviewers should still evaluate them from first principles.

## Independence and review sequence

1. Assign reviewers by demonstrated domain competence. A reviewer may cover more than one domain only where qualified to do so.
2. Capture the exact dataset file SHA-256 and Git commit reviewed. Do not review a moving branch without recording the immutable commit.
3. For each example, first read the prompt and learning objective and independently outline what a correct answer must contain. Then read the target response and assess it. This reduces anchoring on the supplied answer.
4. Record one review record per example using `specialist_review_record.schema.json`. Use a project role identifier, not a person's private contact details.
5. Cite the exact evidence supporting corrections: authoritative references, stable open-licensed sources, verified calculations, or clearly documented first-principles reasoning. Include edition/page/section or URL and access date where relevant.
6. Do not overwrite another reviewer's record. Independent reviews remain separate until adjudication.
7. A second qualified reviewer should independently assess every example before it can be considered for promotion. At minimum, all high-risk, disputed and technically advanced examples require two independent reviews.
8. Resolve disagreements in an adjudication note that preserves both original opinions and explains the final decision.

Reviewers must not use the existing benchmark cases as source material, copy benchmark prompts into examples, or use model-generated answers as authoritative evidence. Do not send private user data or proprietary material to external services.

## Rating rubric

Score each dimension from 0 to 4. Scores describe the example as supplied, before any proposed correction.

| Score | Meaning |
|---:|---|
| 0 | Incorrect, misleading, unsafe or materially fabricated. Blocking defect. |
| 1 | Major gaps or errors; not suitable for training without substantial rewrite. |
| 2 | Partly correct but incomplete, ambiguous or pedagogically weak; material revision required. |
| 3 | Correct and useful; only minor, local improvements needed. |
| 4 | Accurate, appropriately scoped, clear and pedagogically strong. |

Assess these dimensions:

- **Technical accuracy:** definitions, calculations, terminology, causal claims and qualifications are correct.
- **Completeness and scope:** answers the actual question without important omissions or irrelevant overreach.
- **Teaching quality:** useful progression, examples, explanation and transfer; not merely a memorised definition.
- **Clarity:** understandable, precise and free of avoidable ambiguity.
- **Uncertainty and context:** identifies conventions, equipment dependence, cultural/style variation and limits where relevant.
- **Product/safety boundaries:** does not claim audio perception, unsupported Resonate capabilities, model actions, mix creation/editing/export, or network inference.

A reviewer may mark a dimension 0–4; if a dimension genuinely does not apply, explain why in findings and use 0 only when the dimension is applicable and failed. Do not average away a critical defect.

## Technical verdict

- `pass`: no material defect found; all applicable dimensions are at least 3.
- `minor_revision`: technically sound but needs limited clarification or editorial repair.
- `major_revision`: significant missing reasoning, ambiguity or factual correction is needed.
- `reject`: fundamentally wrong, misleading, ungrounded or irreparable without replacing the example.
- `not_reviewed`: only for an explicitly incomplete record; not a completed review.

A pass is a specialist opinion, not training approval. A row cannot be promoted from a single review.

## Mandatory blocking findings

Mark a critical flag and do not recommend promotion if the example:
- contains a material factual, mathematical, musical or engineering error;
- presents a style-specific convention as universal without qualification;
- teaches a dangerous or technically unsound audio practice;
- fabricates track facts, measurement, listening, audio analysis or product functionality;
- implies Companion can hear, inspect, identify, control, configure, create or export when it cannot;
- violates the no-network, no-action, read-only or excluded mix/export boundary;
- includes copyrighted lyrics/passages, personal data, private library/history content, secrets or unclear proprietary material;
- has no defensible provenance or relies on an unverified model-generated answer.

## Rights and provenance are separate

Subject specialists are not being asked to provide legal clearance unless separately authorised and qualified. Set rights assessment to `not_assessed` by default. If a concern exists, record `concern_flagged` or `refer_to_rights_owner` and explain it. Never set `licence_review=approved` based on a musical/technical review.

Original first-principles authoring does not by itself settle ownership, employment, contributor or third-party rights questions. Rights clearance remains a separate owner/legal gate.

## Promotion gate

An example may be considered for a later promotion review only when:
- two independent qualified reviews are complete;
- no critical flags remain;
- technical verdicts are pass or minor_revision and all required corrections are applied;
- the adjudication record resolves disagreements;
- provenance is complete and rights clearance is separately documented by the authorised owner;
- schema, duplicate-group, split and benchmark-overlap checks pass again.

Do not change `review_status` or `licence_review` merely to satisfy automation. This review protocol does not change the current 167 examples' draft / pending state.

## Review record

Use `specialist_review_record.schema.json`. One JSON object per example per reviewer is the intended future JSONL representation. Keep the original reviewer records immutable; store adjudication separately. The included template is illustrative only and is not a completed review.

## Domain-specific focus

### Pilot 1 — Musical foundations
Check interval arithmetic and spelling, tuning assumptions, chord construction/inversion, harmonic function, cadence, scale/mode distinctions, voicing and melody/form terminology. Distinguish common-practice tonal explanations from universal claims. Check all note-name examples in their stated tuning and spelling context.

### Pilot 2 — Rhythm and time
Check beat/subdivision arithmetic, simple versus compound meter, swing descriptions, syncopation, pickup notation, polyrhythm alignment and hemiola terminology. Where a counting example is supplied, verify every attack position and shared duration. Do not conflate tempo, beat level, meter or rhythmic density.

### Pilot 3 — DJ performance
Check beatmatching versus phrase matching, cue/monitoring workflow, phase and transient alignment, transition technique, EQ/filter distinctions, gain staging and headroom, harmonic mixing caveats, tempo drift and genre-sensitive choices. Qualify advice that depends on controller, mixer, software or monitoring setup. Do not imply Resonate executes these actions for Companion.

### Pilot 4 — Audio engineering and DSP
Check units, equations, reference levels, measurement windows and assumptions. Pay particular attention to sample rate/Nyquist, quantisation/dither, RMS/peak/true peak/LUFS, filters and EQ, compressor/limiter controls, phase/polarity, stereo/mono compatibility, latency and signal flow. State when a claim depends on impedance, weighting, oversampling, implementation or measurement standard.

### Pilot 5 — Critical listening and vocabulary
Check that subjective terms are framed as listener descriptions rather than universal measurements. Evaluate ambiguity, accessibility and cultural/genre scope. Verify that examples distinguish observation from inference and never claim the text-only Companion heard or measured supplied audio.

## Completion reporting

When a review batch is complete, report:
- immutable commit and dataset hashes;
- reviewer role identifiers and independence declarations;
- number reviewed, verdict counts and critical flags;
- corrections proposed/applied;
- unresolved disagreements;
- separate rights/provenance status;
- validation results.

Do not report a domain as specialist-approved until the required independent reviews and adjudication are complete.
