# Resonate Model Research Lab

The Model Research Lab is an offline-first, reproducible research workspace for selecting and specialising a compact **musical AI** for Resonate. It is research tooling only: it is not an Android inference runtime and it does not add model actions to Companion.

## Product-owner constraints

- Maximum complete installed model package: **300 MB** (300,000,000 bytes; decimal MB).
- User-facing inference must be entirely on-device and offline.
- No cloud inference, remote model services, network fallback, telemetry, remote teacher calls, or automatic model downloads.
- No model tool calls, app actions, or action proposals. Research outputs are text and clarification only.
- No mix creation, generation, evolution, editing, rebuilding, or exporting capability.
- Keep the deterministic Companion available independently of any model.
- Do not download candidate weights automatically. Researchers must provision approved files separately and run experiments with network access disabled.

## Research objective

Select the smallest model that delivers useful, reliable music knowledge and Resonate-specific assistance within the hard package-size ceiling. General-purpose benchmark scores are secondary to musical competence, factuality, refusal boundaries, and mobile-device behaviour.

## Candidate decision

**SmolLM2-135M-Instruct Q4_K_M is the sole initial candidate.** The 360M option is deferred and will be reconsidered only if user feedback and measured limitations justify it. See [candidate register](candidate_register.md) and [candidate lock](approved_candidate_lock.json). The reported 105 MB weight size is not an exact-byte or complete-package audit.

## Musical curriculum and data

See [musical curriculum](musical_curriculum.md) and [training-example schema](training_example.schema.json). The current technical candidate is [Technical Knowledge Pilot 7](datasets/technical_knowledge_252_pilot_7.jsonl): 252 original AI-assisted examples derived from the 252 approved non-product knowledge records, with 226 train and 26 validation examples. Each row retains its source record ID, path and pinned source commit, plus explicit non-independent AI-assistant review metadata. The 43-case benchmark remains separate. Technical review is complete, but `licence_review` remains pending until the project owner explicitly authorizes this 252-record corpus; no training promotion or training run has occurred. The older 217-example pilots remain preserved as legacy research data and are not included in Pilot 7. All product knowledge is excluded from Pilot 7 pending owner approval.

## Lab layout

- `benchmark_protocol.md`: fixed offline execution, runner, generation, output-integrity and review protocol.
- `benchmark_cases.jsonl`: 43 versioned evaluation cases (16 validation, 27 held-out); this remains separate from training data.
- `benchmark_case.schema.json`: benchmark case format.
- `training_example.schema.json`: supervised training-example format.
- `musical_curriculum.md`: domains, teaching objectives, data governance and adaptation sequence.
- `datasets/`: draft corpus pilots and review instructions.
- `tools/model_lab/validate_training_corpus.py`: offline corpus integrity and promotion-gate validator.
- `tools/model_lab/audit_model_package.py`: deterministic complete-package size and SHA-256 audit.
- `tools/model_lab/audit_gguf_metadata.py`: read-only GGUF header and metadata validation; does not execute tokenization or inference.
- `tools/model_lab/package_model_artifact.py`: lossless chunking/reassembly with per-part and whole-file SHA-256 verification.
- `tools/model_lab/prepare_source_model_snapshot.py`: prepares an owner-provisioned pinned source snapshot without downloading model files.
- [Source model provisioning](source_model_artifact/README.md): exact upstream source inputs, chunking and repository upload instructions.
- [Reproducible quantization](reproducible_quantization.md): owner-provisioned conversion process and quarantined first attempt.
- [Model artifact storage and offline APK packaging](model_artifact_storage_and_offline_packaging.md): repository limits and the bundled-model build plan.
- [Pinned llama.cpp reference-runner workflow](../../.github/workflows/model-reference-runner.yml): builds a local CLI from the pinned source revision without downloading model weights.
- `tools/model_lab/score_benchmark.py`: validates model outputs and prepares a transparent review report.
- `tools/model_lab/run_offline_baseline.py`: runs the fixed 43-case baseline through the pinned local CLI inside a network-isolated container.
- `tools/model_lab/run_decoding_diagnostic.py`: compares two decoding settings using only the 16 validation cases; the 27 held-out cases are excluded.
- `.github/workflows/diagnose-offline-decoding.yml`: runs the validation-only decoding diagnostic offline and uploads immutable outputs.
- `licenses/Apache-2.0.txt` and `licenses/SMOLLM2-NOTICE.md`: retain the model's upstream licence and attribution notice for complete-package auditing and future distribution.
- `.github/workflows/run-offline-model-baseline.yml`: verifies exact model/runner artifacts, executes the baseline with Docker networking disabled and uploads raw outputs for human review.
- `.github/workflows/model-lab-validation.yml`: fast Python syntax and model-lab unit-test workflow. The existing Android CI trigger is unchanged and may also run on research-only pushes; the fast check supplements rather than replaces it.
- `reviews/`: human rubric scores, one JSONL record per case and candidate.

## First experiment and approval gates

The first model experiment is the unmodified 135M baseline. The project owner provisioned the exact pinned source checkpoint and tokenizer/configuration assets in draft release 504012764. The approved conversion workflow retrieved only those exact assets, verified their identities and bytes, and produced the locked Resonate GGUF recorded in `approved_candidate_lock.json`. An earlier CI attempt that fetched source weights directly is quarantined and remains ineligible. The app and inference runner never download model weights; the only permitted CI retrieval is the explicitly approved, exact-asset draft-release conversion workflow. The controlled baseline runs with Docker networking disabled.

The 252-example Pilot 7 dataset is technically approved but remains rights-pending; its promotion gate must fail until the owner authorization record is explicitly approved. The older 217-example corpus has separate, scoped rights authorizations, but its 167 musical examples remain draft and its 50 product examples are not part of Pilot 7. No training run has yet been executed. Training is authorised as the next research milestone after the 252-record rights gate, benchmark refresh, and baseline comparison are complete. No APK integration, user exposure, packaging or release is authorised. Teacher-generated synthetic data and distillation remain excluded unless separately approved.

## Musical corpus quality assurance

The first-pass desk review of Musical Foundations Pilots 1–5 (167 examples) is recorded in [the musical corpus QA report](reviews/musical_corpus_pilots_1_5_qa.md). Three wording refinements were made to RHT-022, DJ-025 and DSP-009. All 167 examples remain draft; project-owner rights authorization is recorded separately from technical promotion. This review is not independent specialist certification or training approval. The expanded 43-case benchmark remains separate; held-out cases are never used for training.

## Specialist review preparation

The structured review process for Musical Intelligence Pilots 1–5 is defined in [the specialist review protocol](reviews/specialist_review_protocol.md), with a machine-readable [review-record schema](reviews/specialist_review_record.schema.json) and [illustrative record template](reviews/specialist_review_record.template.json). Reviews are per-example, independent and evidence-backed. Specialist review is separate from rights clearance and does not itself approve training.


## Musical Intelligence editorial refinement

The editorial refinement of Pilots 1–5 is documented in [the editorial refinement report](reviews/musical_intelligence_editorial_refinement.md). Prompt and learning-objective templates were diversified in Pilots 4 and 5; corpus integrity and benchmark separation were rechecked. All 167 musical examples remain draft with project-owner rights authorization approved.


## AI-assisted internal review

A substantive AI-assisted desk review of all 167 examples in Pilots 1–5 is documented in [the review report](reviews/ai_assisted_internal_review_pilots_1_5.md), with per-example records in [the review JSONL](reviews/ai_assisted_internal_review_pilots_1_5.jsonl). Six corrections were identified and applied. The review is explicitly non-independent; no training approval or rights clearance is implied.


## Source-backed technical verification

The six corrections identified in the AI-assisted internal review were checked against external technical references in [the source-backed verification report](reviews/source_backed_technical_verification_pilots_1_5.md). Two small precision refinements were applied to DSP-006 (anti-alias filter transition band) and DSP-039 (T20/T30 estimation of RT60). This is a focused evidence check, not independent specialist certification or rights clearance. The legacy 167 musical examples remain draft. The separate 252-record technical corpus is AI-assistant-approved but its owner model-use authorization is pending.


## Corpus provenance and rights readiness

The corpus-wide audit of all 217 pilot examples is recorded in [the provenance and rights-readiness report](reviews/corpus_provenance_rights_readiness_audit.md). It documents AI-assisted authorship, pinned source-code references, and project-owner authorization for all 217 examples under RRUL 1.0. The subsequent AI-assisted technical QA of all 50 Product Knowledge examples is recorded in [the Pilot 6 technical QA report](reviews/product_knowledge_pilot_6_ai_technical_qa.md). Rights authorization and AI-assisted review are not the same as technical training promotion.


## Baseline run 1 — quality gate

The first 33-case offline execution completed and passed artifact, isolation and output-coverage checks. Its preliminary AI-assisted failure triage is documented in [offline baseline run 1](reviews/offline_baseline_run_1_ai_triage.md). The raw run artifact is preserved unchanged; this is an execution baseline, not a passing model-quality result. The candidate is blocked from Android integration and training pending qualified rubric review and separate approvals. The next diagnostic varies repeat penalty and output budget on validation cases only; held-out cases remain excluded from tuning.


## Decoding diagnostic 1 — no candidate promotion

The validation-only comparison completed successfully (12 validation cases × 2 settings; all 21 held-out cases excluded). Neither repeat penalty 1.1 nor a 512-token budget corrected the model's factuality, repetition or Resonate product-grounding failures. The longer budget amplified verbosity and degeneration in several outputs. The raw artifact is preserved unchanged; see [decoding diagnostic 1 triage](reviews/decoding_diagnostic_1_ai_triage.md). SmolLM2-135M remains blocked from APK integration and user-facing generative use. This diagnostic is not a substitute for independent specialist review or separate approval of any adaptation.


## Model failure analysis and adaptation readiness

The baseline and validation-only decoding comparison are consolidated in [the model failure analysis and adaptation-readiness gate](reviews/model_failure_analysis_and_adaptation_readiness.md). The candidate remains blocked. The report separates observed failures from unproven root-cause hypotheses, defines the required independent human review, and lays out a proposed adaptation sequence. It does not authorise training, distillation, runtime integration or user exposure.


## Current training candidate — Technical Knowledge Pilot 7

The current candidate is the 252-row `technical_knowledge_252_pilot_7.jsonl` dataset. It transforms one approved technical knowledge record into one supervised example. It contains 226 training rows and 26 validation rows, split by complete source pilot groups to avoid same-pilot leakage. It excludes all 129 product knowledge records, all 217 legacy training examples, and the 43 benchmark cases. The held-out benchmark remains sealed and separate.

Every example preserves `source_record_id`, `source_record_path` and the pinned source commit `4a5534257005a1c8968bf306de3cf238dbdf9089`. Its `review_status=approved` reflects the AI-assistant-approved source record and is explicitly non-independent. Its `licence_review=pending` is deliberate. See [the provenance/rights audit](reviews/technical_corpus_252_rights_readiness_audit.md) and [the owner authorization request](reviews/technical_corpus_252_model_use_authorization.md). Do not run the promotion gate or training until the owner authorization is recorded.
