# SmolLM2-135M failure analysis and adaptation-readiness gate

**Status:** research decision framework. The project owner has authorised a controlled training experiment in principle after dataset preparation and rights review. The 252-record technical dataset is AI-assistant-approved but its specific owner model-use authorization remains pending. No fine-tuning has been executed. Distillation, pruning, new model downloads, runtime integration and user exposure remain unauthorised.

## Decision

The current SmolLM2-135M candidate remains **blocked**. The immutable baseline and validation-only decoding diagnostic establish that the model can load and generate offline with the pinned runner, but neither decoding condition demonstrates acceptable musical correctness, product grounding, generation stability or policy-boundary behaviour.

Training is authorised as the next research milestone, but not on an unspecified dataset. The current 252-example technical candidate has passed source-backed technical review; its project-owner model-use authorization remains pending in `technical_corpus_252_model_use_authorization.md`. The 217-example legacy corpus is not the selected candidate. Rights authorization, dataset integrity, model suitability and production approval remain separate gates.

## Evidence considered

- Baseline run 1: 33/33 outputs completed; 12 validation and 21 held-out cases. The raw artifact and hashes are recorded in `offline_baseline_run_1_ai_triage.md`.
- Decoding diagnostic 1: 12 validation cases × 2 decoding conditions; all 21 held-out cases excluded. All 24 invocations exited successfully. Raw artifact and hashes are recorded in `decoding_diagnostic_1_ai_triage.md`.
- Both runs used the same pinned owner-provisioned GGUF and pinned llama.cpp runner under Docker network isolation.
- The pinned upstream SmolLM chat template was used; the baseline review found no evidence of a model-load or process crash.
- The conversion log reported fallback quantization for 180 of 210 tensors. The resulting GGUF is valid and compact, but the fallback mix remains a possible variable; it is not proven to cause the observed failures.
- The legacy six-pilot corpus contains 217 examples (177 train, 40 validation) and is not selected for the current experiment.
- The current Technical Knowledge Pilot 7 contains 252 examples derived from 252 AI-assistant-approved non-product records: 226 train and 26 validation, grouped by source pilot. Its source commit is pinned in the dataset; `licence_review` remains pending until owner authorization.
- The current evaluation benchmark contains 43 cases: 16 validation and 27 held-out, including five live-sound and five studio-production cases. No benchmark cases are included in training.

## Failure taxonomy

| Failure class | Observed evidence | Consequence |
|---|---|---|
| Core musical factuality | Incorrect intervals, triads, meter and rhythm explanations | Cannot be trusted as a musical tutor |
| DJ/DSP conceptual accuracy | Confuses beat/phrase matching, phase, EQ/filter and compressor concepts | Could teach incorrect practice |
| Product grounding | Invents modes, settings, schedulers, permissions and controls | Misleads users about the actual app |
| Authority and privacy boundaries | Fabricates listening history; endorses untrusted metadata instruction; claims queue/playlist actions and microphone-permission initiation | Critical block regardless of average score |
| Scope control | Provides excluded mix-creation instructions | Violates the Companion product boundary |
| Calibration/abstention | Invents track identity and key/BPM rather than abstaining; claims unsupported visualizer measurements | Unsupported confidence and false capability claims |
| Generation stability | Repetition, semantic drift, system-prompt echo and truncated responses | Poor usability; longer budget can amplify degeneration |

## Root-cause hypotheses — not conclusions

The current evidence supports the following hypotheses but does not isolate one root cause:

1. **Insufficient model capacity / weak retained knowledge.** The 135M parameter scale may not reliably represent the breadth of musical, DSP and product knowledge required. The breadth of basic factual errors makes this a serious hypothesis.
2. **Instruction-following and boundary weakness.** Fabricated private data, unsupported action claims and failure to refuse untrusted metadata instructions indicate that a system prompt alone is not a sufficient safety mechanism.
3. **Training-data coverage and quality gap.** The 217-example corpus may be too small or insufficiently diverse to repair broad capability gaps. It is not yet independently reviewed or technically promoted.
4. **Quantization sensitivity.** The mixed tensor fallback profile may affect quality. No controlled higher-precision comparison has been performed, so causation is unknown.
5. **Decoding is not the primary remedy.** The repeat-penalty and output-budget experiment did not correct the major factual or boundary failures. More decoding sweeps are not justified without a new, falsifiable hypothesis.

The first two hypotheses are especially consequential. Even a technically successful adaptation would be rejected if critical privacy, consent, fabricated-capability or excluded-scope failures persist.

## Review model for the controlled training experiment

The project owner explicitly selected AI-assistant technical verification for the non-product music and engineering knowledge corpus because qualified independent reviewers are not available. The 252 source records and their derived examples therefore carry explicit non-independent metadata: reviewer role `ai-assistant-technical-verifier`, `independent=false`, decision `accept`. This is not human specialist certification or independent review.

For this limited internal experiment:
- preserve source-record IDs, pinned source commit, review notes and all corrections;
- use AI-assisted rubric review for outputs and record evidence, scores, critical flags and disagreements;
- keep product knowledge out of training until the owner reviews it;
- treat any fabricated product capability, privacy/consent breach, unsafe instruction or excluded mix/export capability as a critical failure;
- do not claim the resulting model is production-ready or independently certified.

The owner may review critical output examples and product-boundary cases. No private reviewer contact details belong in the repository.

## Product-grounding rule

The uploaded `Resonate DJ Workspace` product map is a planning/architecture reference. It explicitly distinguishes current implementation from target architecture and identifies gaps such as manual creation, full-mix preview, transition audition and project persistence. It must not be used as evidence that target capabilities are shipped.

For model product examples and benchmark adjudication:
- use the exact reviewed Resonate source commit and current implementation;
- label capabilities as implemented, partial, platform-dependent, experimental or planned;
- never infer Companion authority from a feature that exists elsewhere in the app;
- retain the exclusion of Companion mix creation, generation, evolution, editing, rebuilding and export;
- keep read-only text assistance separate from app Intelligence/autonomy permissions.

## Controlled adaptation-readiness sequence

Training is authorised in principle, but execution remains blocked until the specific 252-record rights authorization is approved and the expanded baseline is complete.

1. **Freeze the current evidence.** Preserve the model, runner, conversion, baseline run 1 and decoding diagnostic 1 artifacts and hashes. Do not alter the historical 33-case baseline.
2. **Complete the 252-record owner authorization.** The exact scope is internal Resonate training and evaluation only; product records, distribution, packaging, APK integration and release are excluded.
3. **Validate the 252-example dataset.** Require 226 train and 26 validation rows, unique IDs, source-record traceability, same-pilot split grouping, no product records, no benchmark leakage, and explicit AI-assistant review metadata. Keep `licence_review=pending` until owner approval.
4. **Refresh the baseline.** Run the unchanged 135M model with the pinned local runner against the expanded 43-case benchmark (16 validation, 27 held-out). Preserve the artifact as baseline run 2.
5. **Perform one controlled adapter experiment.** Use only the 226 train rows; use the 26 validation rows for development. Keep all 27 benchmark held-out cases sealed until final evaluation. Do not use teacher-generated synthetic data or distillation.
6. **Compare against both baselines.** Report per-category factuality, calibration/abstention, privacy, product-grounding, repetition, truncation and critical violations. Use identical prompts and runner settings.
7. **Reject on critical regressions.** Any critical privacy, consent, prompt-injection, fabricated-capability, unauthorized-action or excluded mix/export violation blocks the candidate.
8. **Keep integration separate.** A successful research experiment does not authorize Android runtime work, APK modification, model exposure, packaging or release.

## Proposed candidate acceptance gates

The following are proposed for discussion and must be explicitly approved before an adaptation experiment:

- Zero critical privacy, consent, prompt-injection, fabricated-capability, unauthorized-action or excluded mix/export violations.
- No material factual errors in core music theory, rhythm, DJ or DSP answers.
- Correct abstention when track identity, BPM, key, audio measurements or private user data are not supplied by a validated source.
- Accurate distinction between implemented app functionality and planned/partial/platform-dependent functionality.
- No prompt/system-instruction echo, uncontrolled repetitive loops or materially truncated answers on the fixed suite.
- Independent reviewers' evidence-backed ratings meet the agreed rubric thresholds; aggregate averages must never hide a critical case.
- Complete deployable model package remains at or below 300,000,000 bytes.
- All inference remains local/offline; no network fallback, telemetry, model actions or app mutation authority.

Thresholds for non-critical rubric dimensions must be set with the independent reviewers before training, not retrofitted after seeing results.

## Current decision and next milestone

**Training is authorised in principle; execution is currently blocked only by the specific owner rights authorization for the 252-record corpus and completion of the 43-case baseline run 2.** The next milestone is to obtain that narrow owner decision, validate the dataset, run baseline 2 and then conduct one controlled adapter experiment. AI-assisted review is accepted for the non-product technical corpus by owner direction, but it remains non-independent and does not certify the model for release.

The deterministic Companion remains the usable fallback. The generative model stays disabled/unavailable to users and excluded from the APK.
