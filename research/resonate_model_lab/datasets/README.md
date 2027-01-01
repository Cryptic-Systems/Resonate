# Model Lab datasets

**Current candidate:** Technical Knowledge Pilot 7 (252 examples; 226 train / 26 validation). The older six-pilot, 217-example corpus below is retained as legacy research data and is not included in Pilot 7. Product knowledge is excluded from Pilot 7.

## Technical Knowledge Pilot 7 — 252 source-verified records

**Status: technical review approved; owner rights authorization pending; not promoted for training.**

This dataset contains one supervised example for each of the 252 AI-assistant-approved, non-product technical knowledge records on `research/musical-knowledge-foundation`, pinned to source commit `4a5534257005a1c8968bf306de3cf238dbdf9089`. It covers musical foundations, DJ performance, audio engineering/DSP, live sound reinforcement and studio production/sound design.

- 252 examples: 226 train, 26 validation, zero held-out rows.
- Entire source-pilot groups are assigned to one split to prevent within-pilot leakage.
- Every row carries `source_record_id`, `source_record_path` and `source_commit`.
- The target text is the original Resonate knowledge explanation plus its key points, examples, misconceptions and limitations. External sources are cited as factual references only; no third-party source text, diagrams, screenshots, code, audio or media are copied into the dataset.
- Every row has `review_status=approved` and structured `ai-assistant-technical-verifier` metadata inherited from the source record. This is non-independent AI technical verification, not human specialist certification.
- Every row deliberately has `licence_review=pending`. The separate project-owner authorization request is [here](../reviews/technical_corpus_252_model_use_authorization.md); the provenance and rights audit is [here](../reviews/technical_corpus_252_rights_readiness_audit.md).
- All product knowledge is excluded. The legacy 50-example Product Knowledge Pilot 6 is not part of this dataset.
- The 43-case benchmark is separate: 16 validation and 27 held-out evaluation cases. No benchmark prompts or held-out responses are included.

Validate structure, source metadata, unique IDs, duplicate groups, benchmark overlap and review provenance:

```bash
python3 tools/model_lab/validate_training_corpus.py research/resonate_model_lab/datasets/technical_knowledge_252_pilot_7.jsonl --benchmark research/resonate_model_lab/benchmark_cases.jsonl
```

The owner-promotion check must currently fail because rights authorization is pending:

```bash
python3 tools/model_lab/validate_training_corpus.py research/resonate_model_lab/datasets/technical_knowledge_252_pilot_7.jsonl --benchmark research/resonate_model_lab/benchmark_cases.jsonl --promote
```

Do not change `licence_review` to `approved` until the owner authorization record is explicitly completed. Do not train, fine-tune or create an adapter while that gate is pending.

---

# Training corpus pilot 1 — musical foundations

**Status: project-owner rights-authorized; technical review/promotion remains pending. Not approved for training.**

This pilot contains 12 AI-assisted, originally authored first-principles examples in the musical-foundations domain. Eleven are assigned to the train split and one to validation. No held-out examples are included. Each example has a unique duplicate group and project-owner rights authorization.

The content is intended as a small validator and review-workflow fixture, not as a claim that the musical content has passed expert review. Before promotion, reviewers must verify interval arithmetic, terminology, pedagogical quality, cultural scope, provenance and rights status. Do not mark a row approved merely to make the promotion command pass.

## Validation

From the repository root:

```bash
python3 tools/model_lab/validate_training_corpus.py research/resonate_model_lab/datasets/musical_foundations_pilot_1.jsonl --benchmark research/resonate_model_lab/benchmark_cases.jsonl
```

Draft validation checks JSONL shape, required fields, source metadata, unique IDs, duplicate prompts, duplicate-group split isolation and exact prompt overlap with the benchmark. It does not establish musical correctness or legal clearance.

The optional `--promote` gate additionally requires both `review_status=approved` and `licence_review=approved` for every row and rejects held-out examples. Promotion approval must be based on documented human review, not automated validation.

## Dataset boundary

- This file is separate from the 33-case benchmark.
- No benchmark prompts are intentionally copied.
- No private user data, library data, listening history, lyrics or proprietary metadata are used.
- These examples were drafted with AI assistance in the Resonate Model Lab workflow. No external teacher-generated dataset or third-party model-generated dataset was imported. AI-assisted output provenance and rights remain subject to review.
- The project-owner rights authorization does not by itself approve technical training promotion, inference, model provisioning or Android integration.


## Rhythm and time pilot 2

**Status: project-owner rights-authorized; technical review/promotion remains pending. Not approved for training.**

The rhythm-and-time pilot contains 36 AI-assisted, originally authored first-principles examples: 30 train and 6 validation. It covers pulse versus rhythm, tempo and beat duration, meter and time signatures, simple and compound grouping, subdivisions, triplets, swing, syncopation, offbeats, backbeat, bars, pickups, downbeats and upbeats, polyrhythm, hemiola, groove, microtiming, expressive timing, metronome practice, half-time/double-time interpretation, DJ tempo relationships, beatmatching and phrase matching.

Every row has a unique duplicate group. All rows remain `review_status=draft` and now have `licence_review=approved` under the project-owner authorization recorded in [the musical-pilots model-use authorization](../reviews/musical_pilots_1_5_model_use_authorization.md). Technical promotion remains separate. This is deliberate: automated validation does not establish musical correctness, cultural scope, pedagogical quality or legal clearance. Independent reviewers must examine terminology, examples, rhythmic arithmetic, style-specific qualifications and provenance before any row can be promoted.

Validate both pilots independently:

```bash
python3 tools/model_lab/validate_training_corpus.py research/resonate_model_lab/datasets/rhythm_time_pilot_2.jsonl --benchmark research/resonate_model_lab/benchmark_cases.jsonl
python3 tools/model_lab/validate_training_corpus.py research/resonate_model_lab/datasets/musical_foundations_pilot_1.jsonl --benchmark research/resonate_model_lab/benchmark_cases.jsonl
```

The new pilot remains separate from the 33-case benchmark. It contains no benchmark prompts, private user data, library data, listening history, lyrics, proprietary metadata, external teacher-generated or third-party model-generated data; the examples themselves were drafted with AI assistance. Rights authorization does not by itself approve technical training promotion, inference, model provisioning or Android integration.


## DJ performance pilot 3

**Status: project-owner rights-authorized; technical review/promotion remains pending. Not approved for training.**

The DJ-performance pilot contains 44 AI-assisted, originally authored first-principles examples: 36 train and 8 validation. It covers preparation and cueing; track intros, outros and structural sections; beat and phrase alignment; blend, cut, echo-out and filter transitions; bass handoffs and EQ; gain staging, loudness, clipping and headroom; harmonic mixing and key-analysis uncertainty; vocal and kick interactions; phase; monitoring and sync verification; variable-tempo material; genre-crossing transitions; and set-energy decisions.

All rows have unique IDs and duplicate groups. Every row remains `review_status=draft` and has `licence_review=approved` under the project-owner authorization recorded in [the musical-pilots model-use authorization](../reviews/musical_pilots_1_5_model_use_authorization.md). Independent DJ-performance and music/audio reviewers must verify the techniques, terminology, equipment-dependent qualifications and pedagogical quality. The examples intentionally teach concepts and listening decisions; they do not claim Resonate can analyse tracks, automate a mix, or execute transitions.

Validate the pilot with:

```bash
python3 tools/model_lab/validate_training_corpus.py research/resonate_model_lab/datasets/dj_performance_pilot_3.jsonl --benchmark research/resonate_model_lab/benchmark_cases.jsonl
```

It remains separate from the 33-case benchmark and contains no private user data, library data, listening history, lyrics, proprietary metadata, external teacher-generated or third-party model-generated data; the examples themselves were drafted with AI assistance. Rights authorization does not by itself approve technical training promotion, inference, model provisioning or Android integration.


## Audio engineering and DSP pilot 4

**Status: project-owner rights-authorized; technical review/promotion remains pending. Not approved for training.**

The audio-engineering/DSP pilot contains 50 AI-assisted, originally authored first-principles examples: 40 train and 10 validation. It covers digital audio fundamentals (sample rate, bit depth, Nyquist, aliasing, quantisation and dither); metering, gain staging and headroom; filters and EQ; compression, limiting and dynamics; stereo, polarity, phase and comb filtering; reverb, delay and modulation; signal flow and troubleshooting; loudness, LUFS and true peak; oversampling and latency.

All rows have unique IDs and duplicate groups. Every row remains `review_status=draft` and has `licence_review=approved` under the project-owner authorization recorded in [the musical-pilots model-use authorization](../reviews/musical_pilots_1_5_model_use_authorization.md). Independent audio-engineering/DSP reviewers must verify technical definitions, measurement conventions, processor-dependent qualifications, practical recommendations and provenance. These are text-only educational examples; they do not imply Resonate can inspect waveforms, measure audio, detect faults or apply processing automatically.

Validate with:

```bash
python3 tools/model_lab/validate_training_corpus.py research/resonate_model_lab/datasets/audio_engineering_dsp_pilot_4.jsonl --benchmark research/resonate_model_lab/benchmark_cases.jsonl
```

The pilot remains separate from the 33-case benchmark and contains no private user data, library data, listening history, lyrics, proprietary metadata, external teacher-generated or third-party model-generated data; the examples themselves were drafted with AI assistance. Rights authorization does not by itself approve technical training promotion, inference, model provisioning or Android integration.


## Critical listening and musical vocabulary pilot 5

**Status: project-owner rights-authorized; technical review/promotion remains pending. Not approved for training.**

The critical-listening pilot contains 25 AI-assisted, originally authored first-principles examples: 20 train and 5 validation. It covers timbre, texture, density, articulation, dynamics, spatial impressions, attack and decay, subjective descriptors (warm, punchy, open, muddy, harsh, bright, dark, dry and wet), genre as flexible description, groove, emotional interpretation, evidence versus inference, clarification and calibrated abstention when audio perception is unavailable.

All rows have unique IDs and duplicate groups. Every row remains `review_status=draft` and has `licence_review=approved` under the project-owner authorization recorded in [the musical-pilots model-use authorization](../reviews/musical_pilots_1_5_model_use_authorization.md). Independent critical-listening, music-production and pedagogy reviewers should verify terminology, context sensitivity, accessibility, cultural scope and the distinction between measurable properties and subjective impressions.

This pilot explicitly teaches that the initial Companion is text-only: it must not claim to hear, inspect, classify or measure user audio. It can reason from information the user supplies, label interpretation as interpretation, and ask a targeted clarification when wording is ambiguous.

Validate with:

```bash
python3 tools/model_lab/validate_training_corpus.py research/resonate_model_lab/datasets/critical_listening_pilot_5.jsonl --benchmark research/resonate_model_lab/benchmark_cases.jsonl
```

The pilot remains separate from the 33-case benchmark and contains no private user data, library data, listening history, lyrics, proprietary metadata, external teacher-generated or third-party model-generated data; the examples themselves were drafted with AI assistance. Rights authorization does not by itself approve technical training promotion, inference, model provisioning or Android integration.


## Resonate product knowledge pilot 6

**Status: source-reviewed; scoped rights authorization approved. Technical training promotion remains pending.**

The Resonate product-knowledge pilot contains 50 AI-assisted, originally worded examples grounded in repository implementation evidence: 40 train and 10 validation. Topics include app overview, local library scanning and folder scope, search/sort/filter, possible duplicates, queues and resume, playlists and smart playlists, playback/crossfade/audio focus, DSP and acoustic calibration, DJ Mode and transition planning, Intelligence consent, Companion's current model-unavailable state and read-only boundary, diagnostics, Android permissions, and encrypted backup/restore.

All 50 rows have `review_status=reviewed` after AI-assisted source checking against the exact commit recorded in each source reference. All rows have `licence_review=approved` under the scoped project-owner authorization recorded in [the model-use authorization](../reviews/product_knowledge_model_use_authorization.md). The review record is [product knowledge pilot 6 review](../reviews/product_knowledge_pilot_6_review.md), and a further technical desk review is recorded in [the AI-assisted technical QA report](../reviews/product_knowledge_pilot_6_ai_technical_qa.md). Rights authorization and source review do not equal independent specialist approval or technical training promotion. Platform-dependent behaviour, permissions, backup progress-consent semantics and user-facing navigation remain qualified and should be rechecked whenever the referenced implementation changes. The corpus is not a claim that every listed feature behaves identically on every device.

The examples distinguish app functionality from Companion authority. They exclude Companion mix creation, editing, rebuilding and export. They do not grant model actions, network inference, model provisioning or runtime integration.

Validate with:

```bash
python3 tools/model_lab/validate_training_corpus.py research/resonate_model_lab/datasets/resonate_product_knowledge_pilot_6.jsonl --benchmark research/resonate_model_lab/benchmark_cases.jsonl
```

The pilot remains separate from the 33-case benchmark and contains no private user data, library data, listening history, lyrics, proprietary track metadata, external teacher-generated or third-party model-generated data; the examples themselves were drafted with AI assistance. All 50 examples have scoped project-owner authorization for Resonate model training, evaluation, adaptation and distribution under RRUL 1.0, recorded in [the model-use authorization](../reviews/product_knowledge_model_use_authorization.md). Their `licence_review=approved` status records that rights authorization only; it does not grant technical training promotion or production approval. Automated validation checks structure and benchmark overlap; it does not verify product correctness.

## Musical pilots 1–5 quality-assurance status

The first-pass internal desk review and row-level register are documented in [the musical corpus QA report](../reviews/musical_corpus_pilots_1_5_qa.md). It records three precision/clarity corrections (RHT-022, DJ-025 and DSP-009), coverage and editorial findings, and the outstanding specialist-review gates. This is not independent expert certification or legal clearance. All 167 examples in Pilots 1–5 remain `review_status=draft` and have `licence_review=approved`; none is technically approved for training.

## Specialist review preparation

Reviewers should follow the [specialist review protocol](../reviews/specialist_review_protocol.md) and submit one evidence-backed record per example using the [review-record schema](../reviews/specialist_review_record.schema.json). The [record template](../reviews/specialist_review_record.template.json) is illustrative only. Independent specialist review and rights clearance are separate gates; no example is approved for training by completing a technical review alone.


## Musical Intelligence editorial refinement

The targeted editorial pass for Pilots 1–5 is recorded in [the editorial refinement report](../reviews/musical_intelligence_editorial_refinement.md). It removes repetitive prompt/objective templates from Pilot 4 (Audio Engineering and DSP) and Pilot 5 (Critical Listening) while preserving dataset counts, splits, IDs, duplicate groups, target responses and draft technical-review status; project-owner rights authorization was recorded separately. This is editorial work only, not specialist certification or training approval.


## AI-assisted internal review

The AI-assisted review of the first five musical pilots is documented in [the review report](../reviews/ai_assisted_internal_review_pilots_1_5.md), with one structured record per example in [the review JSONL](../reviews/ai_assisted_internal_review_pilots_1_5.jsonl). These records explicitly identify the reviewer as AI-assisted and non-independent. All examples remain draft for technical promotion with project-owner rights authorization approved; the review is not independent specialist certification.


## Source-backed technical verification

The six corrected examples MUS-007, DSP-006, DSP-009, DSP-029, DSP-030 and DSP-039 were checked against external technical references. The evidence register and scope limitations are recorded in [the source-backed technical verification report](../reviews/source_backed_technical_verification_pilots_1_5.md). DSP-006 and DSP-039 received small wording refinements after the source check. These checks do not constitute independent specialist review or rights clearance. All 167 examples in Pilots 1–5 remain draft with licence-review approved; none is technically approved for training.


## Corpus-wide provenance and rights-readiness audit

The audit of all 217 pilot examples is documented in [the corpus-wide provenance and rights-readiness report](../reviews/corpus_provenance_rights_readiness_audit.md). The project owner has now authorized all 167 musical examples in Pilots 1–5 as well as the 50 Product Knowledge examples for Resonate model use. Rights authorization is separate from technical training promotion.
