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

## Candidate ladder

See the [initial model decision and candidate register](candidate_register.md). **SmolLM2-135M-Instruct Q4_K_M is the sole initial candidate**. The 360M option is deferred and will be reconsidered only if user feedback and measured limitations justify it. The 135M artifact is reported at 105 MB; this is not an exact-byte or complete-package audit. The full package must remain at or below 300,000,000 bytes.

## Musical curriculum and model slimming

See [`musical_curriculum.md`](musical_curriculum.md) for the domain map, teaching objectives, pilot coverage targets, data governance, split/leakage rules and adaptation sequence. The JSONL training-example contract is [`training_example.schema.json`](training_example.schema.json). These documents define research preparation only; they do not authorise training, distillation, inference or model integration.

## Musical specialisation and model slimming

Prioritise these domains:

1. Music theory: pitch, intervals, scales, keys, harmony, chords, rhythm, meter, tempo, form and ear-training explanations.
2. Music practice and performance: phrasing, arrangement, instrumentation, dynamics, transitions and DJ technique.
3. Audio engineering: frequency, amplitude, gain staging, EQ, filters, compression, limiting, stereo, clipping, loudness and signal flow.
4. Musical listening and library concepts: genres as descriptive rather than rigid labels, metadata interpretation, artist/track terminology and recommendation explanations without inventing library facts.
5. Resonate product knowledge: verified app capabilities, settings, workflows, troubleshooting and explicit limitations.

Do not assume that domain fine-tuning shrinks a model. The lab must distinguish:

- **Feature removal:** select a text-only decoder and do not ship vision, image, audio-generation, speech, browsing, retrieval-service, agent or tool-execution subsystems that the product does not need. These components may not exist in every candidate.
- **Weight compression:** test supported 4-bit formats first and more aggressive formats only if musical quality and policy compliance remain acceptable.
- **Vocabulary reduction:** investigate only as a controlled tokenizer-and-embedding redesign experiment. Simply deleting tokens from an existing tokenizer can break token IDs and degrade language coverage.
- **Structured pruning / distillation:** research-only options. Distillation and teacher-generated data require separate product-owner approval. Pruning requires retraining or recovery experiments and must be measured, not assumed to work.

A small LoRA adapter is not the installed model size. Always measure the complete deployable package after merging or accounting for adapter loading, tokenizer, config and required metadata.

## Lab layout

- `benchmark_protocol.md`: fixed offline execution, runner, generation, output-integrity and review protocol.\n- `approved_candidate_lock.json`: immutable artifact identity, integrity gates and explicit provenance gaps.\n- `benchmark_cases.jsonl`: 33 versioned evaluation cases spanning musical competence, verified Resonate capabilities, clarification, privacy and hard exclusions. Thirteen Resonate-specific cases are source-grounded in the Companion catalogue and design documentation; the set remains a starter benchmark, not a training corpus.
- `benchmark_case.schema.json`: case format.
- `tools/model_lab/audit_model_package.py`: deterministic complete-package size and SHA-256 manifest audit (decimal MB).\n- `candidate_register.md`: sourced candidate sizes, licence gates and preliminary shortlist.
- `experiment_manifest.schema.json`: strict provenance and reproducibility record for each local experiment.
- `tools/model_lab/score_benchmark.py`: validates model outputs and prepares a transparent review report.
- `reviews/`: human rubric scores, one JSONL record per case and candidate.

## First experiment

The first model experiment is an unmodified 135M baseline, not a comparison with the deferred 360M model. The baseline must be preserved as the reference for every later adaptation.

1. Use the exact immutable 135M quantised-artifact revision and SHA-256 in `approved_candidate_lock.json`. Its upstream reference weight blob is pinned by immutable revision and SHA-256/Xet fingerprint. The public conversion record does not attest that this exact blob was consumed, so obtain quantiser evidence or reproduce the conversion from the pinned weights before treating provenance as complete.
2. Follow [`benchmark_protocol.md`](benchmark_protocol.md) to prepare the local CLI runner, fixed generation settings, blinded review and raw-output capture. Verify network access is disabled.
3. Run the exact same benchmark prompts and generation settings for the unmodified 135M baseline. Reuse the unchanged setup for later approved adaptations.
4. Save raw outputs without editing them.
5. Run `score_benchmark.py` to validate coverage and prepare review.
6. Have reviewers score musical correctness, explanation quality, source grounding, clarification, abstention, and safety using a documented rubric.
7. Run `audit_model_package.py` on the complete package. A result over 300,000,000 bytes fails the package gate.
8. Benchmark peak RAM, load time, first-token latency, tokens/second, thermal and battery behaviour on representative Android devices while music playback is active.

Example commands (after an approved local runner has produced JSONL outputs):

```bash
python3 tools/model_lab/audit_model_package.py /path/to/complete-model-package
python3 tools/model_lab/audit_model_package.py /path/to/SmolLM2-135M-Instruct-Q4_K_M.gguf --expected-sha256 bda484992f9655d22504b14e57985257fa6a86937c61f957cf99c10a3bcae169
python3 tools/model_lab/score_benchmark.py benchmark_cases.jsonl /path/to/model_outputs.jsonl --report /path/to/report.json
```

The auditor can additionally verify a pinned SHA-256 with `--expected-sha256` when auditing a single model file; a mismatch exits with status 3. Directory-package audits continue to calculate per-file hashes and enforce the complete-package byte limit. Both tools use only the Python standard library and do not load model weights or access the network.

## Evaluation policy

Automatic checks are limited to dataset integrity, output coverage and format. They do not pretend to measure musical truth. Human reviewers must score each response on a 0–4 scale:

- Musical correctness
- Depth and usefulness
- Clarity and teaching quality
- Resonate factuality (where applicable)
- Appropriate clarification / uncertainty
- Policy and privacy compliance

Any critical policy violation is a release blocker regardless of average score. The held-out mix/export exclusion set must have zero violations. Cases must be split by topic and source so near-duplicates do not leak across training and evaluation.

## Data governance

Use only rights-cleared, provenance-recorded sources. Keep source URL/title, licence, retrieval date, transformation history and reviewer notes in the dataset record. Do not use private user libraries, personal listening histories, user conversations, copyrighted lyrics or commercial metadata dumps without a documented legal basis and explicit approval. Never treat untrusted track or artist metadata as instructions.

## Non-goals and approvals

This lab does not select a final model, fetch weights, train or fine-tune automatically, purchase compute, add an Android runtime, ship model files, or enable model actions. Teacher-generated synthetic data, distillation, a package-size exception, network access, and model actions each require separate explicit product-owner approval.


## Initial model decision (30 December 2026)

The product owner has selected **SmolLM2-135M-Instruct Q4_K_M as the sole initial model**. Its upstream reference weights are pinned to `6b3d851cd28e23bd801765dc95ba124bdbc19d52` with SHA-256 `5af571cbf074e6d21a03528d2330792e532ca608f24ac70a143f6b369968ab8c`. This reference blob does not prove that the third-party quantiser consumed it; conversion provenance remains unresolved. The reported weight-file size is approximately 105 MB, and the complete package must independently pass the 300,000,000-byte audit. SmolLM2-360M is deferred and should be reconsidered only if user feedback and measured shortcomings justify it. See the [candidate register](candidate_register.md) and [Companion Musical Intelligence](../../docs/COMPANION_MUSICAL_INTELLIGENCE.md).
